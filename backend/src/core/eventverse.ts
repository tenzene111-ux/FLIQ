import { randomBytes, timingSafeEqual } from "crypto";
import { prisma } from "../prisma/client.js";
import { getOrCreateWallet } from "./wallet.js";
import { moveAll } from "./ledger.js";
import { coinsToDiamonds } from "./money-rules.js";

// FLIQ EVENTVERSE: events made of one or more rooms. Each room is a normal
// FLIQ LIVE room (LiveStream, Agora) when it runs, so chat, gifts, guests on
// stage and moderators all work as they do in LIVE. This file holds the rules
// shared by the website and the AWS API.

export const MAX_ROOMS = 6;
export const MAX_CREW = 20;
export const MAX_POLLS = 30;
export const MAX_OPTIONS = 6;
export const MAX_QUESTIONS = 500;
export const MAX_TICKET_COINS = 10_000;
export const MAX_CAPACITY = 100_000;
export const MAX_INVITED = 500;
export const MAX_EVENTS_PER_HOUR = 30;
export const REMIND_MINUTES = 15;
/** An event with no end time ends on its own this long after it starts (once no room is live). */
export const DEFAULT_LENGTH_HOURS = 12;

export const VISIBILITY = ["public", "followers", "invite", "link"] as const;
export const REGISTRATION = ["none", "open", "approval"] as const;
export const REPLAY_ACCESS = ["attendees", "everyone", "off"] as const;
export const CREW_ROLES = ["moderator", "speaker", "camera"] as const;
export const ROOM_KINDS = ["video", "audio"] as const;
export const CATEGORIES = ["Music", "Talk", "Gaming", "Education", "Sports", "Comedy", "Business", "Community", "Other"] as const;

/** Paid tickets are sold in FLIQ coins only. Set EVENT_TICKETS=off where that isn't allowed. */
export const ticketsEnabled = () => (process.env.EVENT_TICKETS ?? "on").toLowerCase() !== "off";

export const appUrl = () => (process.env.NEXT_PUBLIC_APP_URL || "https://fliqapp.app").replace(/\/+$/, "");

/** 8 letters and digits, easy to read (no 0/O, 1/I). */
export function newEventCode(): string {
  const abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  return Array.from(randomBytes(8), (b) => abc[b % abc.length]).join("");
}

export const newEventKey = () => randomBytes(12).toString("base64url");

export function eventLink(code: string, visibility: string, key: string | null) {
  const base = `${appUrl()}/e/${code}`;
  return visibility === "link" && key ? `${base}?k=${key}` : base;
}

function sameKey(want: string | null, got: string | null | undefined) {
  if (!want || !got) return false;
  const a = Buffer.from(want);
  const b = Buffer.from(got);
  return a.length === b.length && timingSafeEqual(a, b);
}

async function blocked(a: string, b: string) {
  if (a === b) return false;
  const row = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: a, blockedId: b }, { blockerId: b, blockedId: a }] },
    select: { id: true },
  });
  return Boolean(row);
}

async function follows(followerId: string, followingId: string) {
  const row = await prisma.follow.findFirst({ where: { followerId, followingId, status: "accepted" }, select: { id: true } });
  return Boolean(row);
}

type EventLike = {
  id: string;
  ownerId: string;
  visibility: string;
  invitedIds: string[];
  linkKey: string | null;
  registration: string;
  cancelledAt: Date | null;
};

export type EventRole = "owner" | "moderator" | "speaker" | "camera" | null;

/** The viewer's part in running the event (accepted crew only). */
export async function roleIn(ev: { id: string; ownerId: string }, userId: string | null): Promise<EventRole> {
  if (!userId) return null;
  if (userId === ev.ownerId) return "owner";
  const crew = await prisma.eventCrew.findUnique({ where: { eventId_userId: { eventId: ev.id, userId } }, select: { role: true, status: true } });
  return crew?.status === "accepted" ? (crew.role as EventRole) : null;
}

async function hostsARoom(eventId: string, userId: string) {
  return Boolean(await prisma.eventRoom.findFirst({ where: { eventId, hostId: userId }, select: { id: true } }));
}

export const manages = (role: EventRole) => role === "owner" || role === "moderator";

export type Sight = { ok: true } | { ok: false; status: number; reason: string; need?: "sign_in" | "follow" };

const HIDDEN: Sight = { ok: false, status: 404, reason: "This event doesn't exist or isn't shared with you." };

/** Whether [viewerId] may see the event's page. Invite-only and link-only events answer "not found" to others. */
export async function canSee(ev: EventLike, viewerId: string | null, key: string | null | undefined): Promise<Sight> {
  if (viewerId && viewerId === ev.ownerId) return { ok: true };
  if (viewerId) {
    // Crew can see the event, also while their invite is waiting for an answer.
    const crew = await prisma.eventCrew.findUnique({ where: { eventId_userId: { eventId: ev.id, userId: viewerId } }, select: { status: true } });
    if (crew && crew.status !== "declined") return { ok: true };
    if (await hostsARoom(ev.id, viewerId)) return { ok: true };
  }
  if (viewerId && (await blocked(viewerId, ev.ownerId))) return HIDDEN;
  if (viewerId) {
    const reg = await prisma.eventRegistration.findUnique({ where: { eventId_userId: { eventId: ev.id, userId: viewerId } }, select: { status: true } });
    if (reg?.status === "removed") return HIDDEN;
    if (reg && (reg.status === "registered" || reg.status === "pending")) return { ok: true };
  }
  switch (ev.visibility) {
    case "public":
      return { ok: true };
    case "link":
      return sameKey(ev.linkKey, key) ? { ok: true } : HIDDEN;
    case "invite":
      return viewerId && ev.invitedIds.includes(viewerId) ? { ok: true } : HIDDEN;
    case "followers":
      if (!viewerId) return { ok: false, status: 401, reason: "Sign in to see this event.", need: "sign_in" };
      return (await follows(viewerId, ev.ownerId))
        ? { ok: true }
        : { ok: false, status: 403, reason: "This event is for followers. Follow the host to see it.", need: "follow" };
    default:
      return HIDDEN;
  }
}

/**
 * Whether [userId] may watch the event's rooms: the host and crew always;
 * everyone else once registered, or without registering when the event
 * needs none and they may see it.
 */
export async function mayWatch(ev: EventLike, userId: string | null): Promise<{ ok: true } | { ok: false; reason: string }> {
  if (ev.cancelledAt) return { ok: false, reason: "This event was cancelled." };
  if (!userId) return { ok: false, reason: "Sign in to watch this event." };
  if ((await roleIn(ev, userId)) || (await hostsARoom(ev.id, userId))) return { ok: true };
  if (await blocked(userId, ev.ownerId)) return { ok: false, reason: "You can't join this event." };
  const reg = await prisma.eventRegistration.findUnique({ where: { eventId_userId: { eventId: ev.id, userId } }, select: { status: true } });
  if (reg?.status === "registered") return { ok: true };
  if (reg?.status === "removed") return { ok: false, reason: "The host removed you from this event." };
  if (reg?.status === "pending") return { ok: false, reason: "The host hasn't approved your place yet." };
  if (ev.registration === "none" && ev.visibility !== "link" && (await canSee(ev, userId, null)).ok) return { ok: true };
  return { ok: false, reason: "Register for this event to watch it." };
}

/**
 * Called by the LIVE routes (room pass, join, chat, stage): null when the LIVE
 * isn't an event room or the person may watch it, otherwise why not.
 */
export async function eventRoomBlock(liveStreamId: string, userId: string | null): Promise<string | null> {
  const room = await prisma.eventRoom.findUnique({ where: { liveStreamId }, include: { event: true } });
  if (!room) return null;
  const allowed = await mayWatch(room.event, userId);
  return allowed.ok ? null : allowed.reason;
}

export type EventStatus = "upcoming" | "live" | "ended" | "cancelled";

export function statusOf(ev: { cancelledAt: Date | null; endedAt: Date | null }, rooms: { liveStream: { status: string } | null }[]): EventStatus {
  if (ev.cancelledAt) return "cancelled";
  if (ev.endedAt) return "ended";
  if (rooms.some((r) => r.liveStream?.status === "live")) return "live";
  return "upcoming";
}

// ---------- attendee chat ----------

/** The event's group chat, made on first use. */
export async function ensureEventChat(ev: { id: string; title: string; ownerId: string; conversationId: string | null }) {
  if (ev.conversationId) {
    const existing = await prisma.conversation.findUnique({ where: { id: ev.conversationId }, select: { id: true } });
    if (existing) return existing.id;
  }
  const convo = await prisma.conversation.create({
    data: {
      isGroup: true,
      name: ev.title.slice(0, 60),
      description: "Chat for people going to this FLIQ event.",
      participants: { create: [{ userId: ev.ownerId, role: "owner" }] },
    },
  });
  await prisma.event.update({ where: { id: ev.id }, data: { conversationId: convo.id } });
  return convo.id;
}

export async function addToEventChat(conversationId: string | null, userId: string, role: "admin" | "member" = "member") {
  if (!conversationId) return;
  await prisma.conversationParticipant
    .upsert({
      where: { conversationId_userId: { conversationId, userId } },
      create: { conversationId, userId, role },
      update: role === "admin" ? { role } : {},
    })
    .catch(() => {});
}

export async function removeFromEventChat(conversationId: string | null, userId: string) {
  if (!conversationId) return;
  await prisma.conversationParticipant.deleteMany({ where: { conversationId, userId, role: { not: "owner" } } }).catch(() => {});
}

// ---------- notifications ----------

export async function tellPeople(actorId: string, recipientIds: string[], text: string, code: string) {
  const ids = [...new Set(recipientIds)].filter((id) => id !== actorId);
  if (ids.length === 0) return;
  await prisma.notification.createMany({
    data: ids.map((recipientId) => ({ recipientId, actorId, type: "event", commentText: `${text} [e:${code}]`.slice(0, 300) })),
  });
}

// ---------- tickets ----------

/** Gives a ticket's coins back (before the host is paid). */
export async function refundRegistration(regId: string) {
  const reg = await prisma.eventRegistration.findUnique({ where: { id: regId } });
  if (!reg || reg.paidCoins <= 0 || reg.refunded) return false;
  await getOrCreateWallet(reg.userId);
  await prisma.$transaction(async (tx) => {
    const flipped = await tx.eventRegistration.updateMany({ where: { id: reg.id, refunded: false }, data: { refunded: true } });
    if (flipped.count === 0) return;
    await moveAll(tx, [{ userId: reg.userId, currency: "coins", amount: reg.paidCoins, kind: "event_refund", refId: `${reg.id}:${Date.now()}` }]);
  });
  return true;
}

// ---------- timers (the AWS API runs these every minute) ----------

/** Tells registered people an event starts soon, once. */
export async function sendEventReminders() {
  const soon = new Date(Date.now() + REMIND_MINUTES * 60_000);
  const due = await prisma.event.findMany({
    where: { remindedAt: null, cancelledAt: null, endedAt: null, startsAt: { lte: soon, gte: new Date(Date.now() - 60 * 60_000) } },
    take: 50,
  });
  for (const ev of due) {
    const claimed = await prisma.event.updateMany({ where: { id: ev.id, remindedAt: null }, data: { remindedAt: new Date() } });
    if (claimed.count === 0) continue;
    const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id, status: "registered" }, select: { userId: true } });
    await tellPeople(ev.ownerId, regs.map((r) => r.userId), `starts soon: ${ev.title}`, ev.code);
  }
  return due.length;
}

/** Ends events whose time is over and that have no live room. */
export async function autoEndEvents() {
  const now = Date.now();
  const open = await prisma.event.findMany({
    where: { endedAt: null, cancelledAt: null, startsAt: { lte: new Date(now - 60 * 60_000) } },
    include: { rooms: { include: { liveStream: { select: { status: true } } } } },
    take: 200,
  });
  let ended = 0;
  for (const ev of open) {
    const over = (ev.endsAt ?? new Date(ev.startsAt.getTime() + DEFAULT_LENGTH_HOURS * 3_600_000)).getTime() + 60 * 60_000;
    if (now < over || ev.rooms.some((r) => r.liveStream?.status === "live")) continue;
    await prisma.event.updateMany({ where: { id: ev.id, endedAt: null }, data: { endedAt: new Date() } });
    ended++;
  }
  return ended;
}

/** Pays hosts for tickets once their event has ended (as diamonds, like gifts). */
export async function payOutEndedEvents() {
  const due = await prisma.event.findMany({ where: { endedAt: { not: null }, paidOutAt: null, cancelledAt: null }, take: 50 });
  for (const ev of due) {
    const sold = await prisma.eventRegistration.aggregate({
      where: { eventId: ev.id, refunded: false, paidCoins: { gt: 0 }, status: { in: ["registered", "removed"] } },
      _sum: { paidCoins: true },
    });
    const coins = sold._sum.paidCoins ?? 0;
    const diamonds = coinsToDiamonds(coins);
    if (diamonds > 0) await getOrCreateWallet(ev.ownerId);
    await prisma.$transaction(async (tx) => {
      const claimed = await tx.event.updateMany({ where: { id: ev.id, paidOutAt: null }, data: { paidOutAt: new Date() } });
      if (claimed.count === 0 || diamonds <= 0) return;
      await moveAll(tx, [{ userId: ev.ownerId, currency: "diamonds", amount: diamonds, kind: "event_ticket_sale", refId: ev.id }]);
    });
  }
  return due.length;
}

export async function runEventTimers() {
  await sendEventReminders();
  await autoEndEvents();
  await payOutEndedEvents();
}
