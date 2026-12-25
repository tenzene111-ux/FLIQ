import { randomBytes, timingSafeEqual } from "node:crypto";
import { prisma } from "../prisma/client.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { canSeeCapsule } from "./capsules.js";

// FLIQ PORTALS: shareable doorways between FLIQ experiences, and creators'
// journeys that connect several of them in order.
//
// Every open checks two things for the person opening it:
//   1. the portal (or journey) itself: everyone, followers, people who follow
//      each other, invited people only, or anyone with the secret link;
//   2. what it leads to, with that experience's own rules (a followers-only
//      video stays followers-only, a group chat needs its admin's portal, a
//      time capsule keeps its audience). A portal never widens access.

export const KINDS = ["video", "profile", "chat", "community", "live", "event", "interactive", "capsule", "world"] as const;
export type Kind = (typeof KINDS)[number];

/** Kinds that need a FLIQ feature that isn't built yet (none now: worlds arrived with FLIQ REALM). */
export const COMING: readonly { kind: string; label: string; arrivesWith: string }[] = [];

export const ACCESS = ["everyone", "followers", "mutuals", "invited", "link"] as const;
export type Access = (typeof ACCESS)[number];

export const MAX_PORTALS = 200;
export const MAX_JOURNEYS = 50;
export const MAX_STEPS = 12;
export const MAX_ON_VIDEO = 3;
export const MAX_ON_PROFILE = 6;
export const MAX_INVITED = 200;
export const HISTORY_DAYS = 90;

export const appUrl = () => (process.env.NEXT_PUBLIC_APP_URL || "https://fliqapp.app").replace(/\/+$/, "");

/** 8 letters and digits, easy to read (no 0/O, 1/I). */
export function newCode(): string {
  const abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  return Array.from(randomBytes(8), (b) => abc[b % abc.length]).join("");
}

export const newKey = () => randomBytes(12).toString("base64url");

export function linkFor(path: "p" | "j", code: string, access: string, key: string | null) {
  const base = `${appUrl()}/${path}/${code}`;
  return access === "link" && key ? `${base}?k=${key}` : base;
}

function sameKey(want: string | null, got: string | null | undefined) {
  if (!want || !got) return false;
  const a = Buffer.from(want);
  const b = Buffer.from(got);
  return a.length === b.length && timingSafeEqual(a, b);
}

export async function blockedBetween(a: string, b: string) {
  if (a === b) return false;
  const row = await prisma.blockedUser.findFirst({
    where: {
      OR: [
        { blockerId: a, blockedId: b },
        { blockerId: b, blockedId: a },
      ],
    },
    select: { id: true },
  });
  return Boolean(row);
}

async function follows(followerId: string, followingId: string) {
  const row = await prisma.follow.findFirst({
    where: { followerId, followingId, status: "accepted" },
    select: { id: true },
  });
  return Boolean(row);
}

export type Gate = { ok: true } | { ok: false; status: number; reason: string; need?: "sign_in" | "follow" };

/**
 * Whether [viewerId] may go through a portal or journey with these settings.
 * Invited-only and secret-link ones answer "not found" to everyone else, so
 * their existence isn't given away.
 */
export async function gate(
  p: { ownerId: string; access: string; invitedIds: string[]; linkKey: string | null; enabled: boolean },
  viewerId: string | null,
  key: string | null | undefined,
): Promise<Gate> {
  const hidden: Gate = { ok: false, status: 404, reason: "This portal doesn't exist or isn't shared with you." };
  if (viewerId && viewerId === p.ownerId) return { ok: true };
  if (!p.enabled) return { ok: false, status: 404, reason: "This portal is switched off." };
  if (viewerId && (await blockedBetween(viewerId, p.ownerId))) return hidden;
  switch (p.access) {
    case "everyone":
      return { ok: true };
    case "link":
      return sameKey(p.linkKey, key) ? { ok: true } : hidden;
    case "invited":
      return viewerId && p.invitedIds.includes(viewerId) ? { ok: true } : hidden;
    case "followers":
      if (!viewerId) return { ok: false, status: 401, reason: "Sign in to open this portal.", need: "sign_in" };
      return (await follows(viewerId, p.ownerId))
        ? { ok: true }
        : { ok: false, status: 403, reason: "Only followers can open this portal. Follow to open it.", need: "follow" };
    case "mutuals": {
      if (!viewerId) return { ok: false, status: 401, reason: "Sign in to open this portal.", need: "sign_in" };
      const [a, b] = await Promise.all([follows(viewerId, p.ownerId), follows(p.ownerId, viewerId)]);
      return a && b ? { ok: true } : { ok: false, status: 403, reason: "Only people who follow each other can open this portal." };
    }
    default:
      return hidden;
  }
}

// ---------- what a portal leads to ----------

/** What the app does when someone goes through: open it, join first, or wait for it to start. */
export type Action = "open" | "join" | "wait";

export type Target = {
  kind: Kind;
  id: string;
  title: string;
  subtitle: string;
  imageUrl: string | null;
  owner: ReturnType<typeof serializeUserBrief> | null;
  status?: string;
  startsAt?: string | null;
  /** Kind-specific details the app needs to open it (video id, username, live room...). */
  open: Record<string, unknown>;
};

export type Resolved =
  | { ok: true; action: Action; target: Target }
  | { ok: false; reason: string; fallback?: { kind: "profile"; id: string; username: string; title: string } };

const clip = (s: string | null | undefined, n: number) => {
  const t = (s ?? "").replace(/\s+/g, " ").trim();
  return t.length > n ? `${t.slice(0, n - 1)}…` : t;
};

const userSelect = { ...publicUserSelect, status: true } as const;

async function videoTarget(kind: "video" | "interactive", id: string, viewerId: string | null): Promise<Resolved> {
  const v = await prisma.video.findUnique({
    where: { id },
    select: {
      id: true,
      caption: true,
      thumbnailUrl: true,
      privacy: true,
      status: true,
      userId: true,
      user: { select: userSelect },
    },
  });
  const gone: Resolved = { ok: false, reason: "This video isn't available." };
  if (!v || v.status !== "published" || v.user.status !== "active") return gone;
  const isOwner = viewerId === v.userId;
  if (!isOwner) {
    if (viewerId && (await blockedBetween(viewerId, v.userId))) return gone;
    if (v.privacy === "onlyMe") return gone;
    if (v.privacy === "followers" && !(viewerId && (await follows(viewerId, v.userId)))) {
      return { ok: false, reason: "Only this creator's followers can watch this video.", fallback: profileFallback(v.user) };
    }
  }
  let paths = 0;
  if (kind === "interactive") {
    paths = await prisma.choiceEdge.count({ where: { OR: [{ rootVideoId: id }, { fromVideoId: id }] } });
    if (paths === 0) return { ok: false, reason: "This video is no longer an interactive story." };
  }
  const owner = serializeUserBrief(v.user);
  return {
    ok: true,
    action: "open",
    target: {
      kind,
      id,
      title: clip(v.caption, 80) || (kind === "interactive" ? "Interactive story" : `Video by @${v.user.username}`),
      subtitle: kind === "interactive" ? `Interactive story by @${v.user.username} · you choose` : `Video by @${v.user.username}`,
      imageUrl: v.thumbnailUrl,
      owner,
      open: { videoId: id },
    },
  };
}

function profileFallback(u: { id: string; username: string; displayName: string }) {
  return { kind: "profile" as const, id: u.id, username: u.username, title: u.displayName || u.username };
}

async function profileTarget(id: string, viewerId: string | null): Promise<Resolved> {
  const u = await prisma.user.findUnique({
    where: { id },
    select: { ...userSelect, _count: { select: { followers: true } } },
  });
  if (!u || u.status !== "active" || (viewerId && (await blockedBetween(viewerId, u.id)))) {
    return { ok: false, reason: "This account isn't available." };
  }
  const followers = (u as unknown as { _count?: { followers?: number } })._count?.followers ?? 0;
  return {
    ok: true,
    action: "open",
    target: {
      kind: "profile",
      id: u.id,
      title: u.displayName || u.username,
      subtitle: `@${u.username} · ${followers} ${followers === 1 ? "follower" : "followers"}`,
      imageUrl: u.avatarUrl,
      owner: serializeUserBrief(u),
      open: { username: u.username },
    },
  };
}

async function groupTarget(
  kind: "chat" | "community",
  id: string,
  viewerId: string | null,
  portalOwnerId: string,
): Promise<Resolved> {
  const c = await prisma.conversation.findUnique({
    where: { id },
    select: {
      id: true,
      name: true,
      avatarUrl: true,
      description: true,
      isGroup: true,
      isChannel: true,
      isSaved: true,
      _count: { select: { participants: true } },
    },
  });
  const gone: Resolved = { ok: false, reason: kind === "community" ? "This community isn't available." : "This group chat isn't available." };
  if (!c || c.isSaved) return gone;
  if (kind === "community" ? !c.isChannel : !c.isGroup || c.isChannel) return gone;
  const [mine, owners] = await Promise.all([
    viewerId
      ? prisma.conversationParticipant.findUnique({
          where: { conversationId_userId: { conversationId: id, userId: viewerId } },
          select: { id: true },
        })
      : null,
    prisma.conversationParticipant.findFirst({
      where: { conversationId: id, userId: portalOwnerId, role: { in: ["owner", "admin"] } },
      select: { id: true },
    }),
  ]);
  // A group chat's portal is an invite: it only works while its maker still runs the group.
  if (!mine && kind === "chat" && !owners) return { ok: false, reason: "This invite no longer works." };
  const n = c._count.participants;
  return {
    ok: true,
    action: mine ? "open" : "join",
    target: {
      kind,
      id,
      title: c.name || (kind === "community" ? "Community" : "Group chat"),
      subtitle: `${kind === "community" ? "Community" : "Group chat"} · ${n} ${n === 1 ? "member" : "members"}${
        c.description ? ` · ${clip(c.description, 60)}` : ""
      }`,
      imageUrl: c.avatarUrl,
      owner: null,
      open: { conversationId: id, name: c.name ?? "", isGroup: true, isChannel: c.isChannel },
    },
  };
}

async function liveTarget(kind: "live" | "event", id: string, viewerId: string | null): Promise<Resolved> {
  const s = await prisma.liveStream.findUnique({
    where: { id },
    select: {
      id: true,
      title: true,
      description: true,
      category: true,
      status: true,
      viewerCount: true,
      giftsEnabled: true,
      commentsOn: true,
      guestsEnabled: true,
      roomType: true,
      videoProvider: true,
      scheduledFor: true,
      userId: true,
      user: { select: userSelect },
    },
  });
  if (!s || s.user.status !== "active" || (viewerId && (await blockedBetween(viewerId, s.userId)))) {
    return { ok: false, reason: kind === "event" ? "This event isn't available." : "This LIVE isn't available." };
  }
  const owner = serializeUserBrief(s.user);
  if (s.status === "ended") {
    return {
      ok: false,
      reason: kind === "event" ? "This event has finished." : "This LIVE has ended.",
      fallback: profileFallback(s.user),
    };
  }
  const live = s.status === "live";
  const room = {
    id: s.id,
    title: s.title,
    category: s.category,
    user: owner,
    viewerCount: s.viewerCount,
    giftsEnabled: s.giftsEnabled,
    commentsOn: s.commentsOn,
    videoProvider: s.videoProvider,
    roomType: s.roomType,
    guestsEnabled: s.guestsEnabled,
  };
  return {
    ok: true,
    action: live ? "open" : "wait",
    target: {
      kind,
      id,
      title: clip(s.title, 80) || `LIVE with @${s.user.username}`,
      subtitle: live
        ? `LIVE now · @${s.user.username} · ${s.viewerCount} watching`
        : `${kind === "event" ? "Event" : "LIVE"} by @${s.user.username}`,
      imageUrl: s.user.avatarUrl,
      owner,
      status: s.status,
      startsAt: s.scheduledFor?.toISOString() ?? null,
      open: { room, liveId: s.id },
    },
  };
}

async function capsuleTarget(id: string, viewerId: string | null): Promise<Resolved> {
  const c = await prisma.timeCapsule.findUnique({
    where: { id },
    select: {
      id: true,
      title: true,
      ownerId: true,
      audience: true,
      unlockAt: true,
      unlockedAt: true,
      members: { select: { userId: true, role: true } },
      owner: { select: userSelect },
    },
  });
  const gone: Resolved = { ok: false, reason: "This time capsule isn't available." };
  if (!c || c.owner.status !== "active") return gone;
  if (!viewerId) return { ok: false, reason: "Sign in to see this time capsule." };
  if (!(await canSeeCapsule(c, viewerId))) return gone;
  const open = Boolean(c.unlockedAt);
  return {
    ok: true,
    action: "open",
    target: {
      kind: "capsule",
      id,
      title: clip(c.title, 80) || "Time capsule",
      subtitle: open ? `Time capsule by @${c.owner.username} · open` : `Time capsule by @${c.owner.username} · sealed`,
      imageUrl: c.owner.avatarUrl,
      owner: serializeUserBrief(c.owner),
      status: open ? "open" : "sealed",
      startsAt: c.unlockAt.toISOString(),
      open: { capsuleId: id },
    },
  };
}

/** A FLIQ REALM world (targetId is its code), with the world's own entry rules. */
async function worldTarget(code: string, viewerId: string | null): Promise<Resolved> {
  const r = await prisma.realm.findUnique({
    where: { code },
    select: { code: true, title: true, description: true, ownerId: true, status: true, visibility: true, members: { select: { userId: true, role: true } }, owner: { select: userSelect } },
  });
  const gone: Resolved = { ok: false, reason: "This world isn't available." };
  if (!r || r.owner.status !== "active") return gone;
  if (!viewerId) return { ok: false, reason: "Sign in to enter this world." };
  const member = r.members.find((m) => m.userId === viewerId);
  const crew = r.ownerId === viewerId || member?.role === "editor";
  if (!crew) {
    if (member?.role === "banned" || r.status !== "published" || r.visibility === "private") return gone;
    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: viewerId, blockedId: r.ownerId }, { blockerId: r.ownerId, blockedId: viewerId }] },
      select: { id: true },
    });
    if (blocked) return gone;
    if (r.visibility === "followers") {
      const f = await prisma.follow.findUnique({ where: { followerId_followingId: { followerId: viewerId, followingId: r.ownerId } }, select: { status: true } });
      if (f?.status !== "accepted") return { ok: false, reason: "Only the creator's followers can enter this world." };
    }
  }
  return {
    ok: true,
    action: "open",
    target: {
      kind: "world",
      id: r.code,
      title: clip(r.title, 80) || "World",
      subtitle: `World by @${r.owner.username}`,
      imageUrl: r.owner.avatarUrl,
      owner: serializeUserBrief(r.owner),
      status: r.status,
      open: { realmCode: r.code },
    },
  };
}

/** What a portal of this kind leads to, as [viewerId] may see it. */
export async function resolveTarget(
  kind: string,
  targetId: string,
  viewerId: string | null,
  portalOwnerId: string,
): Promise<Resolved> {
  switch (kind) {
    case "video":
    case "interactive":
      return videoTarget(kind, targetId, viewerId);
    case "profile":
      return profileTarget(targetId, viewerId);
    case "chat":
    case "community":
      return groupTarget(kind, targetId, viewerId, portalOwnerId);
    case "live":
    case "event":
      return liveTarget(kind, targetId, viewerId);
    case "capsule":
      return capsuleTarget(targetId, viewerId);
    case "world":
      return worldTarget(targetId, viewerId);
    default:
      return { ok: false, reason: "This kind of portal isn't available yet." };
  }
}

/**
 * Whether [ownerId] may make a portal to this. Your own things, anything
 * already public, a group you run, a LIVE or event that hasn't ended.
 * Returns the default title, or why not.
 */
export async function mayShare(
  kind: string,
  targetId: string,
  ownerId: string,
): Promise<{ ok: true; title: string } | { ok: false; reason: string }> {
  const coming = COMING.find((c) => c.kind === kind);
  if (coming) return { ok: false, reason: `${coming.label}s arrive with ${coming.arrivesWith}.` };
  if (!(KINDS as readonly string[]).includes(kind)) return { ok: false, reason: "Unknown kind of portal." };
  switch (kind) {
    case "video":
    case "interactive": {
      const v = await prisma.video.findUnique({ where: { id: targetId }, select: { userId: true, privacy: true, status: true } });
      if (!v || v.status !== "published") return { ok: false, reason: "That video isn't available." };
      if (v.userId !== ownerId && v.privacy !== "everyone") return { ok: false, reason: "You can only make portals to other people's public videos." };
      break;
    }
    case "profile": {
      const u = await prisma.user.findUnique({ where: { id: targetId }, select: { status: true } });
      if (!u || u.status !== "active") return { ok: false, reason: "That account isn't available." };
      break;
    }
    case "chat": {
      const m = await prisma.conversationParticipant.findUnique({
        where: { conversationId_userId: { conversationId: targetId, userId: ownerId } },
        select: { role: true, conversation: { select: { isGroup: true, isChannel: true } } },
      });
      if (!m || !m.conversation.isGroup || m.conversation.isChannel) return { ok: false, reason: "Pick a group chat you're in." };
      if (m.role !== "owner" && m.role !== "admin") return { ok: false, reason: "Only a group's owner or admins can make a portal to it." };
      break;
    }
    case "community": {
      const c = await prisma.conversation.findUnique({ where: { id: targetId }, select: { isChannel: true } });
      if (!c?.isChannel) return { ok: false, reason: "That community isn't available." };
      break;
    }
    case "live":
    case "event": {
      const s = await prisma.liveStream.findUnique({ where: { id: targetId }, select: { status: true, scheduledFor: true } });
      if (!s || s.status === "ended") return { ok: false, reason: "That LIVE has ended." };
      if (kind === "event" && !s.scheduledFor) return { ok: false, reason: "Events are scheduled LIVEs. Pick one with a start time." };
      break;
    }
    case "capsule": {
      const c = await prisma.timeCapsule.findUnique({ where: { id: targetId }, select: { ownerId: true } });
      if (!c || c.ownerId !== ownerId) return { ok: false, reason: "You can only make portals to your own time capsules." };
      break;
    }
    case "world": {
      const r = await prisma.realm.findUnique({ where: { code: targetId }, select: { ownerId: true, status: true, visibility: true } });
      if (!r || r.status !== "published") return { ok: false, reason: "Pick a published world." };
      if (r.ownerId !== ownerId && r.visibility !== "public") return { ok: false, reason: "You can only make portals to your own worlds or public ones." };
      break;
    }
  }
  if (await prisma.user.findFirst({ where: { id: ownerId, status: { not: "active" } }, select: { id: true } })) {
    return { ok: false, reason: "Account is not active." };
  }
  const r = await resolveTarget(kind, targetId, ownerId, ownerId);
  if (!r.ok) return { ok: false, reason: r.reason };
  return { ok: true, title: r.target.title };
}

/** Old history goes after HISTORY_DAYS (run by the API's timer). */
export async function purgeOldPortalVisits() {
  const before = new Date(Date.now() - HISTORY_DAYS * 24 * 60 * 60 * 1000);
  const { count } = await prisma.portalVisit.deleteMany({ where: { createdAt: { lt: before } } });
  return count;
}
