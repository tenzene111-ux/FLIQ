import { prisma } from "../prisma/client.js";
import { videoInclude, serializeVideo } from "./serialize.js";
import { getFollowingIdSet } from "./social.js";

/**
 * FLIQ CHOICE: branching video stories. A story starts at one of the creator's
 * published videos (the root). Each clip can end with up to
 * CHOICE_MAX_PER_CLIP buttons, and each button plays another of the creator's
 * clips. Clips made only for a story have status "branch", so they never show
 * in feeds or on profiles, only inside their story.
 */
export const CHOICE_MAX_PER_CLIP = 4;
export const CHOICE_MAX_EDGES = 30;
export const CHOICE_MAX_DEPTH = 8;
export const CHOICE_LABEL_MAX = 40;

/** Clip statuses a story can use. "processing" clips are kept but not shown to viewers yet. */
const USABLE = ["published", "branch", "processing"];
const READY = ["published", "branch"];

export type ChoiceInput = { from: string; to: string; label: string };
export type SceneInput = {
  videoId: string;
  showAt?: number | null;
  countdown?: number | null;
  defaultTo?: string | null;
  endingTitle?: string | null;
};
export const CHOICE_COUNTDOWN_MIN = 3;
export const CHOICE_COUNTDOWN_MAX = 60;

/** The root of the story [videoId] is in, or null when it isn't in one. */
export async function storyRootOf(videoId: string): Promise<string | null> {
  const asRoot = await prisma.choiceEdge.findFirst({ where: { rootVideoId: videoId }, select: { rootVideoId: true } });
  if (asRoot) return videoId;
  const asStep = await prisma.choiceEdge.findFirst({ where: { toVideoId: videoId }, select: { rootVideoId: true } });
  return asStep?.rootVideoId ?? null;
}

/**
 * Whether [viewerId] may watch the story that starts at [root]: the same rules
 * as opening the video itself (published, privacy, not blocked).
 */
export async function canWatchStory(
  root: { userId: string; status: string; privacy: string },
  viewerId: string | null,
): Promise<boolean> {
  if (viewerId === root.userId) return root.status !== "removed";
  if (root.status !== "published") return false;
  if (root.privacy === "onlyMe") return false;
  if (viewerId) {
    const blocked = await prisma.blockedUser.findFirst({
      where: {
        OR: [
          { blockerId: root.userId, blockedId: viewerId },
          { blockerId: viewerId, blockedId: root.userId },
        ],
      },
      select: { id: true },
    });
    if (blocked) return false;
  }
  if (root.privacy === "followers") {
    if (!viewerId) return false;
    const follows = await getFollowingIdSet(viewerId);
    return follows.has(root.userId);
  }
  return true;
}

/**
 * The whole story starting at [rootId], as [viewerId] sees it. Viewers only
 * get clips that are ready to play; the creator also sees clips still
 * processing and how many people picked each choice.
 */
export async function loadStory(rootId: string, viewerId: string | null) {
  const root = await prisma.video.findUnique({ where: { id: rootId }, include: videoInclude(viewerId) });
  if (!root) return null;
  const isMine = viewerId === root.userId;
  const edges = await prisma.choiceEdge.findMany({
    where: { rootVideoId: rootId },
    orderBy: [{ fromVideoId: "asc" }, { order: "asc" }, { createdAt: "asc" }],
    include: { _count: { select: { picks: true } } },
  });
  const clipIds = [...new Set(edges.map((e) => e.toVideoId))];
  const clips = clipIds.length
    ? await prisma.video.findMany({
        where: { id: { in: clipIds }, userId: root.userId, status: { in: isMine ? USABLE : READY } },
        include: videoInclude(viewerId),
      })
    : [];
  const shown = new Set([root.id, ...clips.map((c) => c.id)]);
  // A choice shows only when both ends can be played, and its clip can be
  // reached from the start (hiding a processing clip hides what follows it).
  const reachable = new Set<string>([root.id]);
  let grew = true;
  while (grew) {
    grew = false;
    for (const e of edges) {
      if (reachable.has(e.fromVideoId) && shown.has(e.toVideoId) && !reachable.has(e.toVideoId)) {
        reachable.add(e.toVideoId);
        grew = true;
      }
    }
  }
  const visibleEdges = edges.filter((e) => reachable.has(e.fromVideoId) && reachable.has(e.toVideoId));
  const myPicks = viewerId
    ? await prisma.choicePick.findMany({
        where: { userId: viewerId, edgeId: { in: visibleEdges.map((e) => e.id) } },
        select: { edgeId: true },
      })
    : [];
  const following = await getFollowingIdSet(viewerId);
  const scenes = await prisma.choiceScene.findMany({ where: { rootVideoId: rootId, videoId: { in: [...reachable] } } });
  const progress = viewerId
    ? await prisma.choiceProgress.findUnique({ where: { rootVideoId_userId: { rootVideoId: rootId, userId: viewerId } } })
    : null;
  return {
    rootId: root.id,
    isMine,
    clips: [root, ...clips.filter((c) => reachable.has(c.id))].map((v) => serializeVideo(v, following)),
    // Pick counts are shown to everyone after they choose, like a poll.
    choices: visibleEdges.map((e) => ({ id: e.id, from: e.fromVideoId, to: e.toVideoId, label: e.label, picks: e._count.picks })),
    scenes: scenes.map((sc) => ({
      videoId: sc.videoId,
      showAt: sc.showAt,
      countdown: sc.countdown,
      defaultTo: sc.defaultToVideoId,
      endingTitle: sc.endingTitle,
    })),
    myPicks: myPicks.map((p) => p.edgeId),
    progress:
      progress && reachable.has(progress.currentVideoId)
        ? {
            currentVideoId: progress.currentVideoId,
            path: progress.path,
            completedAt: progress.completedAt?.toISOString() ?? null,
            endingVideoId: progress.endingVideoId,
          }
        : null,
  };
}

/**
 * Checks a creator's new set of choices for the story starting at [rootId].
 * Returns the cleaned choices, or a message saying what's wrong.
 */
export async function checkChoices(
  rootId: string,
  ownerId: string,
  input: ChoiceInput[],
  sceneInput: SceneInput[] = [],
): Promise<
  | { ok: true; choices: (ChoiceInput & { order: number })[]; scenes: SceneInput[] }
  | { ok: false; error: string }
> {
  if (input.length > CHOICE_MAX_EDGES) return { ok: false, error: `A story can have up to ${CHOICE_MAX_EDGES} choices.` };
  const choices = input.map((c) => ({ from: c.from, to: c.to, label: c.label.trim().slice(0, CHOICE_LABEL_MAX) }));
  if (choices.some((c) => !c.label)) return { ok: false, error: "Every choice needs a few words on its button." };

  const targets = new Set<string>();
  const perClip = new Map<string, number>();
  const ordered: (ChoiceInput & { order: number })[] = [];
  for (const c of choices) {
    if (c.to === rootId) return { ok: false, error: "A choice can't lead back to the start." };
    if (c.to === c.from) return { ok: false, error: "A choice can't lead to the same clip." };
    if (targets.has(c.to)) return { ok: false, error: "Each clip can follow only one choice." };
    targets.add(c.to);
    const n = (perClip.get(c.from) ?? 0) + 1;
    if (n > CHOICE_MAX_PER_CLIP) return { ok: false, error: `A clip can end with up to ${CHOICE_MAX_PER_CLIP} choices.` };
    perClip.set(c.from, n);
    ordered.push({ ...c, order: n - 1 });
  }

  // Every choice must hang off the start or off a clip a choice leads to, with
  // no loops, and the story can't go deeper than CHOICE_MAX_DEPTH steps.
  const depth = new Map<string, number>([[rootId, 0]]);
  let grew = true;
  while (grew) {
    grew = false;
    for (const c of ordered) {
      const d = depth.get(c.from);
      if (d !== undefined && !depth.has(c.to)) {
        depth.set(c.to, d + 1);
        grew = true;
      }
    }
  }
  if (ordered.some((c) => !depth.has(c.from) || !depth.has(c.to))) {
    return { ok: false, error: "Every choice has to follow the first video or another choice." };
  }
  if ([...depth.values()].some((d) => d > CHOICE_MAX_DEPTH)) {
    return { ok: false, error: `A story can go up to ${CHOICE_MAX_DEPTH} choices deep.` };
  }

  const clipIds = [...targets];
  if (clipIds.length) {
    const clips = await prisma.video.findMany({
      where: { id: { in: clipIds } },
      select: { id: true, userId: true, status: true, postType: true },
    });
    if (clips.length !== clipIds.length || clips.some((c) => c.userId !== ownerId)) {
      return { ok: false, error: "Choices can only play your own clips." };
    }
    if (clips.some((c) => c.postType !== "video" || !USABLE.includes(c.status))) {
      return { ok: false, error: "One of those clips can't be used. Pick another." };
    }
    // A clip (or the start) belongs to one story only.
    const elsewhere = await prisma.choiceEdge.findFirst({
      where: {
        rootVideoId: { not: rootId },
        OR: [{ toVideoId: { in: [...clipIds, rootId] } }, { rootVideoId: { in: clipIds } }],
      },
      select: { id: true },
    });
    if (elsewhere) return { ok: false, error: "One of those clips is already in another story." };
  } else {
    const inOther = await prisma.choiceEdge.findFirst({ where: { toVideoId: rootId }, select: { id: true } });
    if (inOther) return { ok: false, error: "This video is already a step in another story." };
  }
  // Scene settings: only for clips in this story, sensible times.
  const inStory = new Set([rootId, ...clipIds]);
  const scenes: SceneInput[] = [];
  const seen = new Set<string>();
  for (const sc of sceneInput) {
    if (!inStory.has(sc.videoId) || seen.has(sc.videoId)) continue;
    seen.add(sc.videoId);
    const showAt = sc.showAt == null ? null : Math.round(sc.showAt);
    if (showAt != null && (showAt < 0 || showAt > 3600)) return { ok: false, error: "Choices can show from 0 seconds up to an hour in." };
    const countdown = sc.countdown == null ? null : Math.round(sc.countdown);
    if (countdown != null && (countdown < CHOICE_COUNTDOWN_MIN || countdown > CHOICE_COUNTDOWN_MAX)) {
      return { ok: false, error: `A countdown can be ${CHOICE_COUNTDOWN_MIN} to ${CHOICE_COUNTDOWN_MAX} seconds.` };
    }
    const defaultTo = sc.defaultTo ?? null;
    if (defaultTo && !ordered.some((c) => c.from === sc.videoId && c.to === defaultTo)) {
      return { ok: false, error: "The choice used when time runs out has to be one of that clip's choices." };
    }
    const endingTitle = sc.endingTitle?.trim().slice(0, CHOICE_LABEL_MAX) || null;
    scenes.push({ videoId: sc.videoId, showAt, countdown, defaultTo, endingTitle });
  }
  return { ok: true, choices: ordered, scenes };
}

/**
 * Saves [choices] as the story starting at [rootId]: keeps the picks of
 * choices that stay (same from and to), and deletes "branch" clips the story
 * no longer uses (they can't be seen anywhere else).
 */
export async function saveChoices(
  rootId: string,
  ownerId: string,
  choices: (ChoiceInput & { order: number })[],
  scenes: SceneInput[] = [],
) {
  const before = await prisma.choiceEdge.findMany({ where: { rootVideoId: rootId } });
  const key = (from: string, to: string) => `${from}>${to}`;
  const wanted = new Map(choices.map((c) => [key(c.from, c.to), c]));
  const kept = before.filter((e) => wanted.has(key(e.fromVideoId, e.toVideoId)));
  const removed = before.filter((e) => !wanted.has(key(e.fromVideoId, e.toVideoId)));
  const keptKeys = new Set(kept.map((e) => key(e.fromVideoId, e.toVideoId)));
  const added = choices.filter((c) => !keptKeys.has(key(c.from, c.to)));
  const stillUsed = new Set(choices.map((c) => c.to));
  const dropped = [...new Set(removed.map((e) => e.toVideoId))].filter((id) => !stillUsed.has(id));

  await prisma.$transaction([
    prisma.choiceEdge.deleteMany({ where: { id: { in: removed.map((e) => e.id) } } }),
    // Moving a clip under another choice: free its old slot first.
    ...kept.map((e) => {
      const c = wanted.get(key(e.fromVideoId, e.toVideoId))!;
      return prisma.choiceEdge.update({ where: { id: e.id }, data: { label: c.label, order: c.order } });
    }),
    ...added.map((c) =>
      prisma.choiceEdge.create({
        data: { rootVideoId: rootId, fromVideoId: c.from, toVideoId: c.to, label: c.label, order: c.order },
      }),
    ),
    prisma.video.deleteMany({ where: { id: { in: dropped }, userId: ownerId, status: "branch" } }),
    prisma.choiceScene.deleteMany({ where: { rootVideoId: rootId } }),
    ...(choices.length
      ? scenes.map((sc) =>
          prisma.choiceScene.create({
            data: {
              rootVideoId: rootId,
              videoId: sc.videoId,
              showAt: sc.showAt ?? null,
              countdown: sc.countdown ?? null,
              defaultToVideoId: sc.defaultTo ?? null,
              endingTitle: sc.endingTitle ?? null,
            },
          }),
        )
      : []),
    // Nobody can be part-way through choices that are gone.
    ...(removed.length
      ? [prisma.choiceProgress.deleteMany({ where: { rootVideoId: rootId, completedAt: null, currentVideoId: { in: dropped } } })]
      : []),
  ]);
}

/** When a story's first video is deleted, its "branch" clips go with it. */
export async function deleteStoryClips(rootId: string, ownerId: string) {
  const edges = await prisma.choiceEdge.findMany({ where: { rootVideoId: rootId }, select: { toVideoId: true } });
  if (!edges.length) return;
  await prisma.video.deleteMany({
    where: { id: { in: edges.map((e) => e.toVideoId) }, userId: ownerId, status: "branch" },
  });
}

/**
 * Records [viewerId] tapping choice [edgeId] in the story starting at
 * [rootId] (once per viewer for the counts) and moves their progress on.
 * Returns the updated pick counts for that clip's choices, shown like a poll.
 */
export async function recordPick(rootId: string, viewerId: string, edgeId: string) {
  const edge = await prisma.choiceEdge.findFirst({ where: { id: edgeId, rootVideoId: rootId } });
  if (!edge) return null;
  await prisma.choicePick.upsert({
    where: { edgeId_userId: { edgeId, userId: viewerId } },
    create: { edgeId, userId: viewerId },
    update: {},
  });
  const existing = await prisma.choiceProgress.findUnique({
    where: { rootVideoId_userId: { rootVideoId: rootId, userId: viewerId } },
  });
  // A finished story starts a fresh path when picked through again.
  const path = existing && !existing.completedAt ? [...existing.path, edgeId] : [edgeId];
  await prisma.choiceProgress.upsert({
    where: { rootVideoId_userId: { rootVideoId: rootId, userId: viewerId } },
    create: { rootVideoId: rootId, userId: viewerId, currentVideoId: edge.toVideoId, path },
    update: {
      currentVideoId: edge.toVideoId,
      path: path.slice(-CHOICE_MAX_DEPTH * 4),
      ...(existing?.completedAt ? { completedAt: null, endingVideoId: null, restarts: { increment: 1 } } : {}),
    },
  });
  const siblings = await prisma.choiceEdge.findMany({
    where: { rootVideoId: rootId, fromVideoId: edge.fromVideoId },
    include: { _count: { select: { picks: true } } },
  });
  return { next: edge.toVideoId, counts: siblings.map((e) => ({ id: e.id, picks: e._count.picks })) };
}

/**
 * Saves where [viewerId] is: "start" (opened the story), "restart" (back to the
 * first video) or "end" (watched [videoId], an ending, to the end).
 */
export async function recordProgress(rootId: string, viewerId: string, action: "start" | "restart" | "end", videoId?: string) {
  const where = { rootVideoId_userId: { rootVideoId: rootId, userId: viewerId } };
  const existing = await prisma.choiceProgress.findUnique({ where });
  if (action === "start") {
    if (existing) return existing;
    return prisma.choiceProgress.create({ data: { rootVideoId: rootId, userId: viewerId, currentVideoId: rootId } });
  }
  if (action === "restart") {
    return prisma.choiceProgress.upsert({
      where,
      create: { rootVideoId: rootId, userId: viewerId, currentVideoId: rootId },
      update: { currentVideoId: rootId, path: [], completedAt: null, endingVideoId: null, restarts: { increment: 1 } },
    });
  }
  // "end": only a clip with no choices counts as an ending.
  if (!videoId) return null;
  const inStory =
    videoId === rootId || (await prisma.choiceEdge.findFirst({ where: { rootVideoId: rootId, toVideoId: videoId }, select: { id: true } }));
  const hasChoices = await prisma.choiceEdge.findFirst({ where: { rootVideoId: rootId, fromVideoId: videoId }, select: { id: true } });
  if (!inStory || hasChoices) return null;
  return prisma.choiceProgress.upsert({
    where,
    create: { rootVideoId: rootId, userId: viewerId, currentVideoId: videoId, completedAt: new Date(), endingVideoId: videoId },
    update: { currentVideoId: videoId, completedAt: existing?.completedAt ?? new Date(), endingVideoId: videoId },
  });
}

/** The creator's numbers for a story: who started, finished, where they chose and stopped. */
export async function storyAnalytics(rootId: string) {
  const [edges, progress, scenes] = await Promise.all([
    prisma.choiceEdge.findMany({
      where: { rootVideoId: rootId },
      include: { _count: { select: { picks: true } } },
      orderBy: [{ fromVideoId: "asc" }, { order: "asc" }],
    }),
    prisma.choiceProgress.findMany({
      where: { rootVideoId: rootId },
      select: { currentVideoId: true, completedAt: true, endingVideoId: true, restarts: true },
    }),
    prisma.choiceScene.findMany({ where: { rootVideoId: rootId }, select: { videoId: true, endingTitle: true } }),
  ]);
  const titles = new Map(scenes.map((sc) => [sc.videoId, sc.endingTitle]));
  const hasChoices = new Set(edges.map((e) => e.fromVideoId));
  const endingIds = [...new Set(edges.map((e) => e.toVideoId))].filter((id) => !hasChoices.has(id));
  const finished = progress.filter((p) => p.completedAt);
  const stoppedAt = new Map<string, number>();
  for (const p of progress) if (!p.completedAt) stoppedAt.set(p.currentVideoId, (stoppedAt.get(p.currentVideoId) ?? 0) + 1);
  return {
    started: progress.length,
    finished: finished.length,
    completionRate: progress.length ? Math.round((finished.length / progress.length) * 100) : 0,
    replays: progress.reduce((n, p) => n + p.restarts, 0),
    endings: endingIds.map((id) => ({
      videoId: id,
      title: titles.get(id) ?? null,
      reached: finished.filter((p) => p.endingVideoId === id).length,
    })),
    choices: edges.map((e) => ({ id: e.id, from: e.fromVideoId, to: e.toVideoId, label: e.label, picks: e._count.picks })),
    stoppedAt: [...stoppedAt.entries()].map(([videoId, people]) => ({ videoId, people })),
  };
}
