import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { isOnline } from "./presence.js";
import { moveAll, InsufficientFundsError } from "./ledger.js";
import { getOrCreateWallet } from "./wallet.js";
import {
  ANSWER_WHEN,
  AUDIENCES,
  COIN_PRICE,
  FREE_PER_DAY,
  MAX_ANSWERS,
  MAX_VIDEOS,
  STYLES,
  aiName,
  aiOn,
  buildPrompt,
  callAI,
  cleanAnswer,
  defaultName,
  matchAnswer,
  mayAsk,
  pickVideos,
  publicVideos,
  underCap,
  usedToday,
} from "./agent.js";

// FLIQ AGENT request handlers (/api/agent/...), shared by the website's route
// and the AWS API's controller.
//
// The creator (owner):
//   GET    /agent                          settings, stats, approved answers
//   PATCH  /agent                          settings (enabled, name, style...)
//   GET    /agent/videos                   their public videos, and which it uses
//   POST   /agent/answers                  { question, answer }
//   PATCH  /agent/answers/:id              { question?, answer?, enabled? }
//   DELETE /agent/answers/:id
//   GET    /agent/conversations            who asked what
//   GET    /agent/conversations/:id        one conversation
//   DELETE /agent/conversations/:id        delete it
//   POST   /agent/blocked                  { userId, blocked }
//   POST   /agent/try                      { q } ask your own AI (preview, not saved)
// A visitor:
//   GET    /agent/u/:username              the AI's card and whether you can ask
//   GET    /agent/u/:username/chat         your chat with it
//   POST   /agent/u/:username/ask          { q }
//   DELETE /agent/u/:username/chat         delete your chat

export type Viewer = { id: string; isAdmin: boolean } | null;
const SIGN_IN = () => fail("Sign in to use FLIQ AGENT.", 401);
const NOT_FOUND = () => fail("Not found", 404);

const settingsSchema = z.object({
  enabled: z.boolean().optional(),
  name: z.string().max(40).optional(),
  greeting: z.string().max(200).optional(),
  personality: z.string().max(500).optional(),
  style: z.enum(STYLES).optional(),
  audience: z.enum(AUDIENCES).optional(),
  answerWhen: z.enum(ANSWER_WHEN).optional(),
  knowProfile: z.boolean().optional(),
  knowVideos: z.boolean().optional(),
  videoIds: z.array(z.string().min(1).max(40)).max(MAX_VIDEOS).optional(),
  notes: z.string().max(2000).optional(),
  recommend: z.boolean().optional(),
});
const answerSchema = z.object({
  question: z.string().trim().min(3).max(200),
  answer: z.string().trim().min(1).max(1000),
});
const answerPatch = z.object({
  question: z.string().trim().min(3).max(200).optional(),
  answer: z.string().trim().min(1).max(1000).optional(),
  enabled: z.boolean().optional(),
});
const askSchema = z.object({ q: z.string().trim().min(1, "Ask something").max(500) });
const blockSchema = z.object({ userId: z.string().min(1).max(40), blocked: z.boolean() });

export function agentRateLimit(method: string, path: string[], userId: string) {
  const [a, , c] = path;
  if (method === "POST" && a === "u" && c === "ask") return { bucket: `agent-ask:${userId}`, limit: 30, windowMs: 60 * 60 * 1000 };
  if (method === "POST" && a === "try") return { bucket: `agent-try:${userId}`, limit: 20, windowMs: 60 * 60 * 1000 };
  if (method !== "GET") return { bucket: `agent-write:${userId}`, limit: 120, windowMs: 60 * 60 * 1000 };
  return null;
}

type AgentRow = NonNullable<Awaited<ReturnType<typeof prisma.agent.findUnique>>>;

async function ownAgent(userId: string): Promise<AgentRow> {
  const found = await prisma.agent.findUnique({ where: { userId } });
  if (found) return found;
  const u = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { username: true, displayName: true } });
  return prisma.agent.upsert({
    where: { userId },
    create: { userId, name: defaultName(u.displayName, u.username) },
    update: {},
  });
}

function settingsOut(a: AgentRow) {
  return {
    enabled: a.enabled,
    name: a.name,
    greeting: a.greeting,
    personality: a.personality,
    style: a.style,
    audience: a.audience,
    answerWhen: a.answerWhen,
    knowProfile: a.knowProfile,
    knowVideos: a.knowVideos,
    videoIds: a.videoIds,
    notes: a.notes,
    recommend: a.recommend,
    blockedIds: a.blockedIds,
  };
}

const answerOut = (x: { id: string; question: string; answer: string; enabled: boolean; uses: number }) => ({
  id: x.id,
  question: x.question,
  answer: x.answer,
  enabled: x.enabled,
  uses: x.uses,
});

async function dashboard(a: AgentRow) {
  const week = new Date(Date.now() - 7 * 86400_000);
  const [answers, conversations, asked7d, approved7d, paid] = await Promise.all([
    prisma.agentAnswer.findMany({ where: { agentId: a.id }, orderBy: { createdAt: "asc" } }),
    prisma.agentConversation.count({ where: { agentId: a.id } }),
    prisma.agentMessage.count({ where: { role: "visitor", createdAt: { gte: week }, conversation: { agentId: a.id } } }),
    prisma.agentMessage.count({ where: { role: "agent", kind: "approved", createdAt: { gte: week }, conversation: { agentId: a.id } } }),
    prisma.agentMessage.count({ where: { role: "agent", paid: true, conversation: { agentId: a.id } } }),
  ]);
  return {
    agent: settingsOut(a),
    aiAvailable: aiOn() && (await underCap()),
    freePerDay: FREE_PER_DAY,
    coinPrice: COIN_PRICE,
    stats: { conversations, questionsThisWeek: asked7d, approvedThisWeek: approved7d, paidQuestions: paid },
    answers: answers.map(answerOut),
  };
}

type VideoCard = { id: string; caption: string; thumbnailUrl: string };

async function videoCards(ids: string[], ownerId: string): Promise<Map<string, VideoCard>> {
  if (!ids.length) return new Map();
  const rows = await prisma.video.findMany({
    where: { id: { in: ids }, userId: ownerId, status: "published", privacy: "everyone" },
    select: { id: true, caption: true, thumbnailUrl: true },
  });
  return new Map(rows.map((v) => [v.id, v]));
}

type MsgRow = { id: string; role: string; text: string; kind: string; videoIds: string[]; paid: boolean; createdAt: Date };

async function messagesOut(rows: MsgRow[], ownerId: string) {
  const cards = await videoCards([...new Set(rows.flatMap((m) => m.videoIds))], ownerId);
  return rows.map((m) => ({
    id: m.id,
    role: m.role,
    text: m.text,
    kind: m.kind,
    /** Every reply from the AI carries this label; the app always shows it. */
    label: m.role === "agent" ? (m.kind === "approved" ? "AI · answer approved by the creator" : m.kind === "notice" ? "AI · automatic notice" : "AI-generated") : null,
    videos: m.videoIds.map((id) => cards.get(id)).filter((v): v is VideoCard => Boolean(v)),
    paid: m.paid,
    createdAt: m.createdAt,
  }));
}

/** Works out the AI's reply to one question. Doesn't save anything. */
async function reply(a: AgentRow, q: string, history: { role: string; text: string }[], opts: { preview: boolean }) {
  const owner = await prisma.user.findUniqueOrThrow({
    where: { id: a.userId },
    select: { username: true, displayName: true, bio: true, _count: { select: { followers: true, following: true } } },
  });
  const ownerName = owner.displayName || owner.username;

  if (a.answerWhen === "offline" && !opts.preview && (await isOnline(a.userId))) {
    return { kind: "notice" as const, text: `${ownerName} is on FLIQ right now, so send them a message instead.`, videoIds: [], answerId: null, usedAI: false };
  }

  const answers = await prisma.agentAnswer.findMany({ where: { agentId: a.id, enabled: true } });
  const hit = matchAnswer(answers, q);
  if (hit) return { kind: "approved" as const, text: hit.answer, videoIds: [], answerId: hit.id, usedAI: false };

  const all = a.knowVideos ? await publicVideos(a.userId, a.videoIds) : [];
  const videos = pickVideos(all, q);
  const messages = buildPrompt({
    agentName: a.name,
    owner: a.knowProfile
      ? {
          username: owner.username,
          displayName: owner.displayName,
          bio: owner.bio,
          followers: owner._count.followers,
          following: owner._count.following,
          videoCount: all.length,
        }
      : null,
    ownerHandle: owner.username,
    personality: a.personality,
    style: a.style,
    notes: a.notes,
    recommend: a.recommend && a.knowVideos,
    videos,
    history,
    question: q,
  });
  const ai = await callAI(messages);
  if (!ai) {
    return {
      kind: "notice" as const,
      text: `${a.name} can't answer right now. You can send ${ownerName} a message instead.`,
      videoIds: [],
      answerId: null,
      usedAI: false,
    };
  }
  const allowed = new Set(videos.map((v) => v.id));
  return {
    kind: "ai" as const,
    text: cleanAnswer(ai.answer, owner, a.name),
    videoIds: a.recommend ? [...new Set(ai.videoIds.filter((id) => allowed.has(id)))].slice(0, 3) : [],
    answerId: null,
    usedAI: true,
  };
}

async function owner(method: string, rest: string[], me: string, body: unknown): Promise<Reply> {
  const a = await ownAgent(me);
  const [what, id] = rest;

  if (!what) {
    if (method === "GET") return ok(await dashboard(a));
    if (method === "PATCH") {
      const p = settingsSchema.safeParse(body);
      if (!p.success) return fail(p.error.issues[0]?.message ?? "Invalid settings", 400);
      const d = p.data;
      const me_ = await prisma.user.findUniqueOrThrow({ where: { id: me }, select: { username: true, displayName: true } });
      let videoIds = d.videoIds;
      if (videoIds) {
        const mine = await publicVideos(me, videoIds);
        const okIds = new Set(mine.map((v) => v.id));
        videoIds = videoIds.filter((v) => okIds.has(v));
      }
      const updated = await prisma.agent.update({
        where: { id: a.id },
        data: {
          ...d,
          videoIds,
          name: d.name !== undefined ? aiName(d.name, me_.displayName || me_.username) : undefined,
          greeting: d.greeting?.trim(),
          personality: d.personality?.trim(),
          notes: d.notes?.trim(),
        },
      });
      return ok(await dashboard(updated));
    }
  }

  if (what === "videos" && method === "GET" && !id) {
    const vids = await publicVideos(me);
    const chosen = new Set(a.videoIds);
    return ok({
      allVideos: a.videoIds.length === 0,
      videos: vids.map((v) => ({ id: v.id, caption: v.caption, thumbnailUrl: v.thumbnailUrl, createdAt: v.createdAt, chosen: chosen.has(v.id) })),
    });
  }

  if (what === "answers") {
    if (method === "POST" && !id) {
      const p = answerSchema.safeParse(body);
      if (!p.success) return fail(p.error.issues[0]?.message ?? "Invalid answer", 400);
      if ((await prisma.agentAnswer.count({ where: { agentId: a.id } })) >= MAX_ANSWERS) {
        return fail(`You can have up to ${MAX_ANSWERS} approved answers.`, 400);
      }
      const row = await prisma.agentAnswer.create({ data: { agentId: a.id, ...p.data } });
      return ok({ answer: answerOut(row) }, 201);
    }
    if (id) {
      const row = await prisma.agentAnswer.findFirst({ where: { id, agentId: a.id } });
      if (!row) return NOT_FOUND();
      if (method === "PATCH") {
        const p = answerPatch.safeParse(body);
        if (!p.success) return fail(p.error.issues[0]?.message ?? "Invalid answer", 400);
        return ok({ answer: answerOut(await prisma.agentAnswer.update({ where: { id }, data: p.data })) });
      }
      if (method === "DELETE") {
        await prisma.agentAnswer.delete({ where: { id } });
        return ok({ deleted: true });
      }
    }
  }

  if (what === "conversations") {
    if (method === "GET" && !id) {
      const rows = await prisma.agentConversation.findMany({
        where: { agentId: a.id },
        orderBy: { updatedAt: "desc" },
        take: 100,
        include: {
          visitor: { select: publicUserSelect },
          messages: { orderBy: { createdAt: "desc" }, take: 1 },
          _count: { select: { messages: true } },
        },
      });
      return ok({
        conversations: rows.map((c) => ({
          id: c.id,
          visitor: serializeUserBrief(c.visitor),
          blocked: a.blockedIds.includes(c.visitorId),
          lastText: c.messages[0]?.text ?? "",
          lastRole: c.messages[0]?.role ?? null,
          count: c._count.messages,
          updatedAt: c.updatedAt,
        })),
      });
    }
    if (id) {
      const c = await prisma.agentConversation.findFirst({
        where: { id, agentId: a.id },
        include: { visitor: { select: publicUserSelect }, messages: { orderBy: { createdAt: "asc" }, take: 200 } },
      });
      if (!c) return NOT_FOUND();
      if (method === "GET") {
        return ok({
          id: c.id,
          visitor: serializeUserBrief(c.visitor),
          blocked: a.blockedIds.includes(c.visitorId),
          messages: await messagesOut(c.messages, me),
        });
      }
      if (method === "DELETE") {
        await prisma.agentConversation.delete({ where: { id } });
        return ok({ deleted: true });
      }
    }
  }

  if (what === "blocked" && method === "POST") {
    const p = blockSchema.safeParse(body);
    if (!p.success) return fail("Invalid request", 400);
    const set = new Set(a.blockedIds);
    if (p.data.blocked) set.add(p.data.userId);
    else set.delete(p.data.userId);
    const updated = await prisma.agent.update({ where: { id: a.id }, data: { blockedIds: [...set].slice(0, 1000) } });
    return ok({ blockedIds: updated.blockedIds });
  }

  if (what === "try" && method === "POST") {
    const p = askSchema.safeParse(body);
    if (!p.success) return fail(p.error.issues[0]?.message ?? "Ask something", 400);
    const out = await reply(a, p.data.q, [], { preview: true });
    return ok({
      preview: true,
      reply: (await messagesOut([{ id: "preview", role: "agent", text: out.text, kind: out.kind, videoIds: out.videoIds, paid: false, createdAt: new Date() }], me))[0],
    });
  }

  return NOT_FOUND();
}

async function visitor(method: string, username: string, tail: string | undefined, me: string | null, body: unknown): Promise<Reply> {
  const ownerRow = await prisma.user.findUnique({ where: { username }, select: { id: true, status: true, username: true, displayName: true, avatarUrl: true } });
  if (!ownerRow || ownerRow.status !== "active") return NOT_FOUND();
  const a = await prisma.agent.findUnique({ where: { userId: ownerRow.id } });

  if (!tail && method === "GET") {
    if (!a || !a.enabled) return ok({ agent: null });
    const check = await mayAsk(a, me);
    const used = me ? await usedToday(me) : 0;
    return ok({
      agent: { name: a.name, greeting: a.greeting, style: a.style, owner: { username: ownerRow.username, displayName: ownerRow.displayName, avatarUrl: ownerRow.avatarUrl } },
      canAsk: check.ok,
      reason: check.ok ? null : check.reason,
      freeLeft: Math.max(0, FREE_PER_DAY - used),
      coinPrice: COIN_PRICE,
      aiAvailable: aiOn() && (await underCap()),
    });
  }

  if (!me) return SIGN_IN();
  if (!a) return NOT_FOUND();

  if (tail === "chat") {
    const c = await prisma.agentConversation.findUnique({
      where: { agentId_visitorId: { agentId: a.id, visitorId: me } },
      include: { messages: { orderBy: { createdAt: "asc" }, take: 200 } },
    });
    if (method === "GET") return ok({ messages: c ? await messagesOut(c.messages, a.userId) : [] });
    if (method === "DELETE") {
      if (c) await prisma.agentConversation.delete({ where: { id: c.id } });
      return ok({ deleted: true });
    }
  }

  if (tail === "ask" && method === "POST") {
    const check = await mayAsk(a, me);
    if (!check.ok) return fail(check.reason, 403);
    const p = askSchema.safeParse(body);
    if (!p.success) return fail(p.error.issues[0]?.message ?? "Ask something", 400);

    const existing = await prisma.agentConversation.findUnique({
      where: { agentId_visitorId: { agentId: a.id, visitorId: me } },
      include: { messages: { orderBy: { createdAt: "desc" }, take: 6 } },
    });
    const history = (existing?.messages ?? []).reverse().map((m) => ({ role: m.role, text: m.text }));
    const used = await usedToday(me);
    const mustPay = used >= FREE_PER_DAY;
    if (mustPay) {
      const wallet = await getOrCreateWallet(me);
      // Approved answers are still free, so only stop here if the AI is needed.
      const answers = await prisma.agentAnswer.findMany({ where: { agentId: a.id, enabled: true } });
      if (!matchAnswer(answers, p.data.q) && wallet.balance < COIN_PRICE) {
        return fail(`You've used your ${FREE_PER_DAY} free questions today. Each one now costs ${COIN_PRICE} coin.`, 402);
      }
    }
    const r = await reply(a, p.data.q, history, { preview: false });
    const paid = mustPay && r.usedAI;

    try {
      const saved = await prisma.$transaction(async (tx) => {
        const c = existing
          ? await tx.agentConversation.update({ where: { id: existing.id }, data: { updatedAt: new Date() } })
          : await tx.agentConversation.create({ data: { agentId: a.id, visitorId: me } });
        const asked = await tx.agentMessage.create({ data: { conversationId: c.id, role: "visitor", text: p.data.q } });
        const answered = await tx.agentMessage.create({
          data: { conversationId: c.id, role: "agent", text: r.text, kind: r.kind, videoIds: r.videoIds, answerId: r.answerId, paid },
        });
        if (r.answerId) await tx.agentAnswer.update({ where: { id: r.answerId }, data: { uses: { increment: 1 } } });
        if (paid) await moveAll(tx, [{ userId: me, currency: "coins", amount: -COIN_PRICE, kind: "ai_question", refId: answered.id }]);
        return [asked, answered];
      });
      return ok({
        messages: await messagesOut(saved, a.userId),
        freeLeft: Math.max(0, FREE_PER_DAY - (used + (r.usedAI && !paid ? 1 : 0))),
      });
    } catch (e) {
      if (e instanceof InsufficientFundsError) {
        return fail(`You've used your ${FREE_PER_DAY} free questions today. Each one now costs ${COIN_PRICE} coin.`, 402);
      }
      throw e;
    }
  }

  return NOT_FOUND();
}

export async function agent(method: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  const me = viewer?.id ?? null;
  if (path[0] === "u" && path[1]) return visitor(method, path[1], path[2], me, body);
  if (!me) return SIGN_IN();
  return owner(method, path, me, body);
}
