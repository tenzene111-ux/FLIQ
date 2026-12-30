import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { agoraUid, isAgoraConfigured } from "./agora.js";
import { getOrCreateWallet } from "./wallet.js";
import { InsufficientFundsError, moveAll } from "./ledger.js";
import { coinsToDiamonds } from "./money-rules.js";
import { logLiveEvent } from "./live-events.js";
import {
  CATEGORIES,
  CREW_ROLES,
  MAX_CAPACITY,
  MAX_CREW,
  MAX_EVENTS_PER_HOUR,
  MAX_INVITED,
  MAX_OPTIONS,
  MAX_POLLS,
  MAX_QUESTIONS,
  MAX_ROOMS,
  MAX_TICKET_COINS,
  REGISTRATION,
  REPLAY_ACCESS,
  ROOM_KINDS,
  VISIBILITY,
  addToEventChat,
  canSee,
  ensureEventChat,
  eventLink,
  manages,
  mayWatch,
  newEventCode,
  newEventKey,
  refundRegistration,
  removeFromEventChat,
  roleIn,
  statusOf,
  tellPeople,
  ticketsEnabled,
  type EventRole,
} from "./eventverse.js";

// FLIQ EVENTVERSE request handlers (/api/eventverse/...), shared by the
// website's route and the AWS API's controller.
//
//   GET    /eventverse?tab=upcoming|live|going|hosting   events to show
//   POST   /eventverse                                    create (rooms, crew, settings)
//   GET    /eventverse/:code?k=                           the event as I may see it
//   PATCH  /eventverse/:code                              edit (host)
//   POST   /eventverse/:code/cancel                       cancel; tickets refunded
//   POST   /eventverse/:code/end                          end now; rooms close, host paid
//   POST   /eventverse/:code/register   { k? }            register / buy a ticket
//   DELETE /eventverse/:code/register                     cancel my place (refund before start)
//   GET    /eventverse/:code/people                       registrations (host, moderators)
//   PATCH  /eventverse/:code/people/:username { status }  approve, decline, remove
//   POST   /eventverse/:code/crew/answer { accept }       answer an invite to help run it
//   POST   /eventverse/:code/rooms/:roomId/start          the room's host opens it as a LIVE room
//   POST   /eventverse/:code/rooms/:roomId/presence       watching (every 30 s), for analytics
//   POST   /eventverse/:code/rooms/:roomId/replay { videoId|null }  the room's recording
//   POST   /eventverse/:code/rooms/:roomId/replay-view
//   GET    /eventverse/:code/live?room=                   polls and questions right now
//   POST   /eventverse/:code/polls { question, options, roomId? }
//   PATCH  /eventverse/:code/polls/:id { status }
//   POST   /eventverse/:code/polls/:id/vote { option }
//   POST   /eventverse/:code/questions { text, anonymous?, roomId? }
//   POST   /eventverse/:code/questions/:id/upvote
//   PATCH  /eventverse/:code/questions/:id { status }
//   GET    /eventverse/:code/stats                        analytics (host, moderators)
//   GET    /eventverse/room/:liveStreamId                 is this LIVE an event room? (rooms, cameras)
//   GET    /eventverse/on/user/:username                  a creator's coming events

export type Viewer = { id: string; isAdmin: boolean } | null;
type Query = { k?: string | null; tab?: string | null; room?: string | null };

const SIGN_IN = () => fail("Sign in to use FLIQ EVENTVERSE.", 401);
const NOT_FOUND = () => fail("This event doesn't exist or isn't shared with you.", 404);

const username = z.string().trim().min(1).max(40);
const roomSchema = z.object({
  id: z.string().max(64).optional(),
  name: z.string().trim().min(1).max(40),
  kind: z.enum(ROOM_KINDS).default("video"),
  host: username.optional(),
});
const crewSchema = z.object({
  username,
  role: z.enum(CREW_ROLES),
  room: z.number().int().min(0).max(MAX_ROOMS - 1).nullable().optional(),
  label: z.string().trim().max(30).nullable().optional(),
});
// The fields without defaults: a change (PATCH) only touches what it names.
const eventFields = z.object({
  title: z.string().trim().min(1).max(80),
  description: z.string().trim().max(1000).nullable(),
  category: z.enum(CATEGORIES),
  startsAt: z.string().datetime({ offset: true }),
  endsAt: z.string().datetime({ offset: true }).nullable(),
  visibility: z.enum(VISIBILITY),
  invited: z.array(username).max(MAX_INVITED),
  registration: z.enum(REGISTRATION),
  capacity: z.number().int().min(1).max(MAX_CAPACITY).nullable(),
  ticketCoins: z.number().int().min(0).max(MAX_TICKET_COINS),
  audienceSpeak: z.boolean(),
  questionsReview: z.boolean(),
  replayAccess: z.enum(REPLAY_ACCESS),
  chat: z.boolean(),
  rooms: z.array(roomSchema).min(1).max(MAX_ROOMS),
  crew: z.array(crewSchema).max(MAX_CREW),
});
const eventSchema = eventFields.extend({
  description: eventFields.shape.description.optional(),
  category: eventFields.shape.category.default("Other"),
  endsAt: eventFields.shape.endsAt.optional(),
  visibility: eventFields.shape.visibility.default("public"),
  invited: eventFields.shape.invited.default([]),
  registration: eventFields.shape.registration.default("open"),
  capacity: eventFields.shape.capacity.optional(),
  ticketCoins: eventFields.shape.ticketCoins.default(0),
  audienceSpeak: eventFields.shape.audienceSpeak.default(true),
  questionsReview: eventFields.shape.questionsReview.default(false),
  replayAccess: eventFields.shape.replayAccess.default("attendees"),
  chat: eventFields.shape.chat.default(true),
  crew: eventFields.shape.crew.default([]),
});
const patchSchema = eventFields.partial().extend({ newLink: z.boolean().optional() });
const pollSchema = z.object({
  question: z.string().trim().min(1).max(140),
  options: z.array(z.string().trim().min(1).max(60)).min(2).max(MAX_OPTIONS),
  roomId: z.string().max(64).nullable().optional(),
});
const questionSchema = z.object({
  text: z.string().trim().min(1).max(300),
  anonymous: z.boolean().default(false),
  roomId: z.string().max(64).nullable().optional(),
});

export function eventverseRateLimit(method: string, path: string[], userId: string) {
  const [a, b, c] = path;
  if (method === "POST" && path.length === 0) return { bucket: `ev-create:${userId}`, limit: MAX_EVENTS_PER_HOUR, windowMs: 3_600_000 };
  if (method === "POST" && b === "register") return { bucket: `ev-register:${userId}`, limit: 20, windowMs: 60_000 };
  if (method === "POST" && b === "questions" && !c) return { bucket: `ev-question:${userId}`, limit: 10, windowMs: 60_000 };
  if (method === "POST" && (b === "polls" || b === "questions")) return { bucket: `ev-vote:${userId}`, limit: 60, windowMs: 60_000 };
  if (method !== "GET" && a) return { bucket: `ev-write:${userId}`, limit: 120, windowMs: 60_000 };
  return null;
}

type FullEvent = NonNullable<Awaited<ReturnType<typeof loadEvent>>>;

function loadEvent(code: string) {
  return prisma.event.findUnique({
    where: { code: code.toUpperCase() },
    include: {
      owner: { select: publicUserSelect },
      rooms: { orderBy: { position: "asc" }, include: { liveStream: { select: { id: true, status: true, viewerCount: true, peakViewerCount: true, totalViewers: true, chatCount: true, reactionCount: true, coinsEarned: true, userId: true } } } },
      crew: { orderBy: { createdAt: "asc" } },
    },
  });
}

async function usersByName(names: string[]) {
  const wanted = [...new Set(names.map((n) => n.replace(/^@/, "").toLowerCase()))];
  if (wanted.length === 0) return new Map<string, string>();
  const users = await prisma.user.findMany({ where: { username: { in: wanted, mode: "insensitive" } }, select: { id: true, username: true } });
  return new Map(users.map((u) => [u.username.toLowerCase(), u.id]));
}

async function briefs(ids: string[]) {
  if (ids.length === 0) return new Map<string, ReturnType<typeof serializeUserBrief>>();
  const users = await prisma.user.findMany({ where: { id: { in: [...new Set(ids)] } }, select: publicUserSelect });
  return new Map(users.map((u) => [u.id, serializeUserBrief(u)]));
}

/** Checks the settings and works out who is who. */
async function resolveSettings(ownerId: string, data: z.infer<typeof patchSchema>, current: FullEvent | null) {
  const startsAt = data.startsAt ? new Date(data.startsAt) : current?.startsAt;
  const endsAt = data.endsAt === undefined ? current?.endsAt ?? null : data.endsAt ? new Date(data.endsAt) : null;
  if (!startsAt) return { error: "Pick when the event starts." };
  if (data.startsAt && startsAt.getTime() < Date.now() - 5 * 60_000 && (!current || current.startsAt.getTime() !== startsAt.getTime())) {
    return { error: "Pick a start time in the future." };
  }
  if (startsAt.getTime() > Date.now() + 366 * 86_400_000) return { error: "Events can be up to a year ahead." };
  if (endsAt && endsAt.getTime() <= startsAt.getTime()) return { error: "The end has to be after the start." };
  if (endsAt && endsAt.getTime() - startsAt.getTime() > 7 * 86_400_000) return { error: "An event can last up to 7 days." };

  const ticketCoins = data.ticketCoins ?? current?.ticketCoins ?? 0;
  const registration = data.registration ?? current?.registration ?? "open";
  if (ticketCoins > 0 && !ticketsEnabled()) return { error: "Paid tickets aren't available here yet." };
  if (ticketCoins > 0 && registration !== "open") return { error: "Paid events use open registration: people get their place when they buy a ticket." };

  const names = [...(data.invited ?? []), ...(data.rooms ?? []).map((r) => r.host ?? "").filter(Boolean), ...(data.crew ?? []).map((c) => c.username)];
  const byName = await usersByName(names);
  const idOf = (n: string) => byName.get(n.replace(/^@/, "").toLowerCase());
  const missing = names.find((n) => !idOf(n));
  if (missing) return { error: `No FLIQ account called @${missing.replace(/^@/, "")}.` };

  const invitedIds = data.invited ? [...new Set(data.invited.map((n) => idOf(n)!))].filter((id) => id !== ownerId) : undefined;

  let rooms: { id?: string; name: string; kind: string; hostId: string }[] | undefined;
  if (data.rooms) {
    rooms = data.rooms.map((r) => ({ id: r.id, name: r.name, kind: r.kind, hostId: r.host ? idOf(r.host)! : ownerId }));
    if (new Set(rooms.map((r) => r.name.toLowerCase())).size !== rooms.length) return { error: "Give each room its own name." };
  }

  let crew: { userId: string; role: string; room: number | null; label: string | null }[] | undefined;
  if (data.crew) {
    crew = data.crew.map((c) => ({ userId: idOf(c.username)!, role: c.role, room: c.room ?? null, label: c.label?.trim() || null }));
    if (crew.some((c) => c.userId === ownerId)) return { error: "You're the host already; add other people as crew." };
    if (new Set(crew.map((c) => c.userId)).size !== crew.length) return { error: "Each person can have one job at the event." };
    const roomCount = (rooms ?? current?.rooms ?? []).length;
    for (const c of crew) {
      if (c.role !== "moderator" && (c.room === null || c.room >= roomCount)) return { error: "Pick a room for each speaker and camera." };
      if (c.role === "moderator") c.room = null;
      if (c.role !== "camera") c.label = null;
    }
    const perRoom = new Map<number, number>();
    for (const c of crew) if (c.room !== null) perRoom.set(c.room, (perRoom.get(c.room) ?? 0) + 1);
    if ([...perRoom.values()].some((n) => n > 7)) return { error: "A room can have up to 7 speakers and cameras besides its host." };
  }
  return { startsAt, endsAt, invitedIds, rooms, crew, ticketCoins, registration };
}

/** Saves rooms and crew, keeping rooms that already ran. Tells newly invited crew. */
async function saveRoomsAndCrew(ev: FullEvent, rooms: { id?: string; name: string; kind: string; hostId: string }[] | undefined, crew: { userId: string; role: string; room: number | null; label: string | null }[] | undefined) {
  if (rooms) {
    const keep = new Set(rooms.map((r) => r.id).filter(Boolean));
    const gone = ev.rooms.filter((r) => !keep.has(r.id));
    if (gone.some((r) => r.liveStreamId)) return "A room that has already been live can't be removed.";
    await prisma.$transaction(async (tx) => {
      await tx.eventRoom.deleteMany({ where: { id: { in: gone.map((r) => r.id) } } });
      // Move positions out of the way, then set them in order.
      await tx.eventRoom.updateMany({ where: { eventId: ev.id }, data: { position: { increment: 100 } } });
      for (const [i, r] of rooms.entries()) {
        const existing = r.id ? ev.rooms.find((x) => x.id === r.id) : undefined;
        if (existing) {
          await tx.eventRoom.update({
            where: { id: existing.id },
            data: { position: i, name: r.name, ...(existing.liveStreamId ? {} : { kind: r.kind, hostId: r.hostId }) },
          });
        } else {
          await tx.eventRoom.create({ data: { eventId: ev.id, position: i, name: r.name, kind: r.kind, hostId: r.hostId } });
        }
      }
    });
  }
  if (crew) {
    const roomIds = (await prisma.eventRoom.findMany({ where: { eventId: ev.id }, orderBy: { position: "asc" }, select: { id: true } })).map((r) => r.id);
    const before = new Map(ev.crew.map((c) => [c.userId, c]));
    const keepIds = new Set(crew.map((c) => c.userId));
    const removed = ev.crew.filter((c) => !keepIds.has(c.userId));
    await prisma.eventCrew.deleteMany({ where: { eventId: ev.id, userId: { in: removed.map((c) => c.userId) } } });
    for (const c of removed) if (c.status === "accepted") await removeFromEventChat(ev.conversationId, c.userId);
    const invite: string[] = [];
    for (const c of crew) {
      const roomId = c.room === null ? null : roomIds[c.room] ?? null;
      const old = before.get(c.userId);
      if (old) {
        const changed = old.role !== c.role;
        await prisma.eventCrew.update({
          where: { id: old.id },
          data: { role: c.role, roomId, label: c.label, ...(changed && old.status === "declined" ? { status: "invited" } : {}) },
        });
        if (changed && old.status === "declined") invite.push(c.userId);
      } else {
        await prisma.eventCrew.create({ data: { eventId: ev.id, userId: c.userId, role: c.role, roomId, label: c.label } });
        invite.push(c.userId);
      }
    }
    await tellPeople(ev.ownerId, invite, `asked you to help run an event: ${ev.title}`, ev.code);
  }
  return null;
}

async function myRegistration(eventId: string, userId: string | null) {
  if (!userId) return null;
  return prisma.eventRegistration.findUnique({ where: { eventId_userId: { eventId, userId } } });
}

async function replayFor(videoId: string | null) {
  if (!videoId) return null;
  const v = await prisma.video.findUnique({
    where: { id: videoId },
    select: { id: true, videoUrl: true, hlsUrl: true, thumbnailUrl: true, duration: true, status: true },
  });
  if (!v || v.status === "removed" || (!v.videoUrl && !v.hlsUrl)) return null;
  return { videoId: v.id, playbackUrl: v.videoUrl ?? v.hlsUrl, hlsUrl: v.hlsUrl, thumbnailUrl: v.thumbnailUrl, duration: v.duration };
}

async function view(ev: FullEvent, me: string | null, key: string | null | undefined) {
  const role = await roleIn(ev, me);
  const reg = await myRegistration(ev.id, me);
  const watch = await mayWatch(ev, me);
  const status = statusOf(ev, ev.rooms);
  const registered = await prisma.eventRegistration.count({ where: { eventId: ev.id, status: "registered" } });
  const people = await briefs([...ev.rooms.map((r) => r.hostId), ...ev.crew.map((c) => c.userId)]);
  const showReplay = status === "ended" && ev.replayAccess !== "off" && (ev.replayAccess === "everyone" || watch.ok || role !== null);
  const rooms = await Promise.all(
    ev.rooms.map(async (r) => ({
      id: r.id,
      name: r.name,
      kind: r.kind,
      host: people.get(r.hostId) ?? null,
      live: r.liveStream?.status === "live",
      liveStreamId: watch.ok && r.liveStream?.status === "live" ? r.liveStream.id : null,
      viewerCount: r.liveStream?.status === "live" ? r.liveStream.viewerCount : 0,
      replay: showReplay ? await replayFor(r.replayVideoId) : null,
      replayVideoId: manages(role) ? r.replayVideoId : undefined,
      canStart: Boolean(me) && (me === r.hostId || role === "owner") && status !== "ended" && status !== "cancelled",
    })),
  );
  const crewVisible = ev.crew.filter((c) => c.status === "accepted" || manages(role) || c.userId === me);
  const inChat = Boolean(ev.conversationId && me && (role !== null || reg?.status === "registered"));
  return {
    event: {
      code: ev.code,
      title: ev.title,
      description: ev.description,
      category: ev.category,
      startsAt: ev.startsAt.toISOString(),
      endsAt: ev.endsAt?.toISOString() ?? null,
      status,
      visibility: ev.visibility,
      registration: ev.registration,
      capacity: ev.capacity,
      spotsLeft: ev.capacity ? Math.max(0, ev.capacity - registered) : null,
      registered,
      ticketCoins: ev.ticketCoins,
      audienceSpeak: ev.audienceSpeak,
      questionsReview: ev.questionsReview,
      replayAccess: ev.replayAccess,
      hasChat: Boolean(ev.conversationId),
      link: eventLink(ev.code, ev.visibility, ev.visibility === "link" && (role === "owner" || sameLinkShare(ev, key)) ? ev.linkKey : null),
      owner: serializeUserBrief(ev.owner),
      rooms,
      crew: crewVisible.map((c) => ({
        user: people.get(c.userId) ?? null,
        role: c.role,
        roomId: c.roomId,
        label: c.label,
        status: manages(role) || c.userId === me ? c.status : undefined,
      })),
    },
    me: {
      role,
      registration: reg ? { status: reg.status, paidCoins: reg.paidCoins, refunded: reg.refunded } : null,
      canWatch: watch.ok,
      watchReason: watch.ok ? null : watch.reason,
      canManage: manages(role),
      chatId: inChat ? ev.conversationId : null,
      crewInvite: me ? (ev.crew.find((c) => c.userId === me && c.status === "invited") ? { role: ev.crew.find((c) => c.userId === me)!.role } : null) : null,
    },
  };
}

/** A link-only event's link with its key is shown to people who arrived through it. */
function sameLinkShare(ev: FullEvent, key: string | null | undefined) {
  return Boolean(key && ev.linkKey && key === ev.linkKey);
}

function cardOf(ev: { code: string; title: string; category: string; startsAt: Date; endsAt: Date | null; ticketCoins: number; registration: string; cancelledAt: Date | null; endedAt: Date | null }, owner: ReturnType<typeof serializeUserBrief> | null, rooms: { liveStream: { status: string } | null }[], registered: number) {
  return {
    code: ev.code,
    title: ev.title,
    category: ev.category,
    startsAt: ev.startsAt.toISOString(),
    endsAt: ev.endsAt?.toISOString() ?? null,
    status: statusOf(ev, rooms),
    ticketCoins: ev.ticketCoins,
    registration: ev.registration,
    rooms: rooms.length,
    registered,
    owner,
  };
}

async function cards(evs: { id: string; code: string; title: string; category: string; startsAt: Date; endsAt: Date | null; ticketCoins: number; registration: string; cancelledAt: Date | null; endedAt: Date | null; ownerId: string; rooms: { liveStream: { status: string } | null }[] }[]) {
  const owners = await briefs(evs.map((e) => e.ownerId));
  const counts = evs.length
    ? await prisma.eventRegistration.groupBy({ by: ["eventId"], where: { eventId: { in: evs.map((e) => e.id) }, status: "registered" }, _count: { _all: true } })
    : [];
  const countOf = new Map(counts.map((c) => [c.eventId, c._count._all]));
  return evs.map((e) => cardOf(e, owners.get(e.ownerId) ?? null, e.rooms, countOf.get(e.id) ?? 0));
}

const roomsLive = { rooms: { select: { liveStream: { select: { status: true } } } } } as const;

async function list(me: string | null, tab: string) {
  const soon = new Date(Date.now() - 12 * 3_600_000);
  if (tab === "going" || tab === "hosting") {
    if (!me) return SIGN_IN();
    const where =
      tab === "going"
        ? { registrations: { some: { userId: me, status: { in: ["registered", "pending"] } } } }
        : { OR: [{ ownerId: me }, { crew: { some: { userId: me, status: { in: ["accepted", "invited"] } } } }] };
    const evs = await prisma.event.findMany({ where, include: roomsLive, orderBy: { startsAt: "desc" }, take: 100 });
    return ok({ events: await cards(evs) });
  }
  const following = me ? (await prisma.follow.findMany({ where: { followerId: me, status: "accepted" }, select: { followingId: true } })).map((f) => f.followingId) : [];
  const blockedIds = me
    ? (await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: me }, { blockedId: me }] }, select: { blockerId: true, blockedId: true } })).flatMap((b) => [b.blockerId, b.blockedId]).filter((id) => id !== me)
    : [];
  const seen = [
    { visibility: "public" },
    ...(following.length ? [{ visibility: "followers", ownerId: { in: following } }] : []),
    ...(me ? [{ visibility: "invite", invitedIds: { has: me } }] : []),
  ];
  const evs = await prisma.event.findMany({
    where: {
      cancelledAt: null,
      endedAt: null,
      startsAt: tab === "live" ? undefined : { gte: soon },
      OR: seen,
      ...(blockedIds.length ? { ownerId: { notIn: blockedIds } } : {}),
      ...(tab === "live" ? { rooms: { some: { liveStream: { status: "live" } } } } : {}),
    },
    include: roomsLive,
    orderBy: { startsAt: "asc" },
    take: 60,
  });
  return ok({ events: await cards(evs) });
}

async function create(me: string, body: unknown) {
  const parsed = eventSchema.safeParse(body);
  if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the event details.", 422);
  const data = parsed.data;
  const resolved = await resolveSettings(me, data, null);
  if ("error" in resolved) return fail(resolved.error!, 422);
  const mine = await prisma.event.count({ where: { ownerId: me, endedAt: null, cancelledAt: null } });
  if (mine >= 30) return fail("You can have up to 30 events coming up at once.", 422);
  let code = newEventCode();
  for (let i = 0; i < 3 && (await prisma.event.findUnique({ where: { code }, select: { id: true } })); i++) code = newEventCode();
  const ev = await prisma.event.create({
    data: {
      code,
      ownerId: me,
      title: data.title,
      description: data.description ?? null,
      category: data.category,
      startsAt: resolved.startsAt,
      endsAt: resolved.endsAt,
      visibility: data.visibility,
      invitedIds: resolved.invitedIds ?? [],
      linkKey: data.visibility === "link" ? newEventKey() : null,
      registration: data.registration,
      capacity: data.capacity ?? null,
      ticketCoins: resolved.ticketCoins,
      audienceSpeak: data.audienceSpeak,
      questionsReview: data.questionsReview,
      replayAccess: data.replayAccess,
    },
  });
  const full = (await loadEvent(ev.code))!;
  const err = await saveRoomsAndCrew(full, resolved.rooms, resolved.crew);
  if (err) return fail(err, 422);
  if (data.chat) await ensureEventChat(full);
  if (data.visibility === "invite") await tellPeople(me, resolved.invitedIds ?? [], `invited you to an event: ${ev.title}`, ev.code);
  return ok(await view((await loadEvent(ev.code))!, me, null), 201);
}

async function edit(ev: FullEvent, me: string, body: unknown) {
  if (ev.ownerId !== me) return fail("Only the host can change the event.", 403);
  if (ev.cancelledAt || ev.endedAt) return fail("This event is over, so it can't be changed.", 400);
  const parsed = patchSchema.safeParse(body);
  if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the event details.", 422);
  const data = parsed.data;
  const resolved = await resolveSettings(me, data, ev);
  if ("error" in resolved) return fail(resolved.error!, 422);
  if (data.ticketCoins !== undefined && data.ticketCoins !== ev.ticketCoins) {
    const paid = await prisma.eventRegistration.count({ where: { eventId: ev.id, paidCoins: { gt: 0 } } });
    if (paid > 0) return fail("People have bought tickets, so the price can't change.", 422);
  }
  if (data.capacity) {
    const registered = await prisma.eventRegistration.count({ where: { eventId: ev.id, status: "registered" } });
    if (data.capacity < registered) return fail(`${registered} people are already registered, so the limit can't be lower than that.`, 422);
  }
  const visibility = data.visibility ?? ev.visibility;
  const newlyInvited = resolved.invitedIds ? resolved.invitedIds.filter((id) => !ev.invitedIds.includes(id)) : [];
  await prisma.event.update({
    where: { id: ev.id },
    data: {
      title: data.title,
      description: data.description === undefined ? undefined : data.description,
      category: data.category,
      startsAt: data.startsAt ? resolved.startsAt : undefined,
      endsAt: data.endsAt === undefined ? undefined : resolved.endsAt,
      visibility: data.visibility,
      invitedIds: resolved.invitedIds,
      linkKey: visibility === "link" ? (data.newLink || !ev.linkKey ? newEventKey() : undefined) : null,
      registration: data.registration,
      capacity: data.capacity === undefined ? undefined : data.capacity,
      ticketCoins: data.ticketCoins,
      audienceSpeak: data.audienceSpeak,
      questionsReview: data.questionsReview,
      replayAccess: data.replayAccess,
      ...(data.startsAt && resolved.startsAt.getTime() !== ev.startsAt.getTime() ? { remindedAt: null } : {}),
    },
  });
  const err = await saveRoomsAndCrew(ev, resolved.rooms, resolved.crew);
  if (err) return fail(err, 422);
  if (data.chat === true) {
    const id = await ensureEventChat(ev);
    const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id, status: "registered" }, select: { userId: true } });
    for (const r of regs) await addToEventChat(id, r.userId);
  }
  if (visibility === "invite") await tellPeople(me, newlyInvited, `invited you to an event: ${data.title ?? ev.title}`, ev.code);
  if (data.startsAt && resolved.startsAt.getTime() !== ev.startsAt.getTime()) {
    const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id, status: "registered" }, select: { userId: true } });
    await tellPeople(me, regs.map((r) => r.userId), `moved to a new time: ${data.title ?? ev.title}`, ev.code);
  }
  return ok(await view((await loadEvent(ev.code))!, me, null));
}

async function closeRooms(ev: FullEvent) {
  const now = new Date();
  for (const r of ev.rooms) {
    if (r.liveStream?.status !== "live") continue;
    await prisma.$transaction([
      prisma.liveStream.update({ where: { id: r.liveStream.id }, data: { status: "ended", endedAt: now, whepUrl: null } }),
      prisma.liveParticipant.updateMany({ where: { liveStreamId: r.liveStream.id, status: "accepted", leftAt: null }, data: { leftAt: now, status: "left" } }),
    ]);
    await logLiveEvent(r.liveStream.id, "LIVE_ENDED", ev.ownerId);
  }
}

async function cancel(ev: FullEvent, me: string) {
  if (ev.ownerId !== me) return fail("Only the host can cancel the event.", 403);
  if (ev.cancelledAt) return ok(await view(ev, me, null));
  if (ev.endedAt) return fail("This event has already ended.", 400);
  await prisma.event.update({ where: { id: ev.id }, data: { cancelledAt: new Date() } });
  await closeRooms(ev);
  const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id } });
  for (const r of regs) if (r.paidCoins > 0 && !r.refunded) await refundRegistration(r.id);
  await tellPeople(
    me,
    regs.filter((r) => r.status === "registered" || r.status === "pending").map((r) => r.userId),
    ev.ticketCoins > 0 ? `cancelled an event; your coins are back: ${ev.title}` : `cancelled an event: ${ev.title}`,
    ev.code,
  );
  return ok(await view((await loadEvent(ev.code))!, me, null));
}

async function endNow(ev: FullEvent, me: string) {
  if (ev.ownerId !== me) return fail("Only the host can end the event.", 403);
  if (ev.cancelledAt) return fail("This event was cancelled.", 400);
  if (!ev.endedAt) {
    if (ev.startsAt.getTime() > Date.now() && !ev.rooms.some((r) => r.liveStream)) return fail("The event hasn't started. Cancel it instead.", 400);
    await prisma.event.update({ where: { id: ev.id }, data: { endedAt: new Date() } });
    await closeRooms(ev);
  }
  return ok(await view((await loadEvent(ev.code))!, me, null));
}

async function register(ev: FullEvent, me: string, body: unknown) {
  const key = (body as { k?: string } | null)?.k ?? null;
  const sight = await canSee(ev, me, key);
  if (!sight.ok) return sight.status === 404 ? NOT_FOUND() : fail(sight.reason, sight.status);
  if (ev.cancelledAt) return fail("This event was cancelled.", 400);
  if (ev.endedAt) return fail("This event has ended.", 400);
  if (await roleIn(ev, me)) return fail("You're running this event, so you don't need a place.", 400);
  const existing = await myRegistration(ev.id, me);
  if (existing?.status === "registered" || existing?.status === "pending") return ok(await view(ev, me, key));
  if (existing?.status === "removed") return fail("The host removed you from this event.", 403);
  if (existing?.status === "declined") return fail("The host didn't approve your place.", 403);
  if (ev.capacity) {
    const taken = await prisma.eventRegistration.count({ where: { eventId: ev.id, status: "registered" } });
    if (taken >= ev.capacity) return fail("This event is full.", 409);
  }
  const status = ev.registration === "approval" ? "pending" : "registered";
  const price = ev.ticketCoins;
  if (price > 0) {
    if (!ticketsEnabled()) return fail("Paid tickets aren't available here yet.", 400);
    await getOrCreateWallet(me);
    try {
      await prisma.$transaction(async (tx) => {
        const reg = existing
          ? await tx.eventRegistration.update({ where: { id: existing.id }, data: { status, paidCoins: price, refunded: false } })
          : await tx.eventRegistration.create({ data: { eventId: ev.id, userId: me, status, paidCoins: price } });
        await moveAll(tx, [{ userId: me, currency: "coins", amount: -price, kind: "event_ticket", refId: `${reg.id}:${Date.now()}` }]);
      });
    } catch (e) {
      if (e instanceof InsufficientFundsError) return fail(`You need ${price} coins for a ticket.`, 402);
      throw e;
    }
  } else if (existing) {
    await prisma.eventRegistration.update({ where: { id: existing.id }, data: { status, paidCoins: 0, refunded: false } });
  } else {
    await prisma.eventRegistration.create({ data: { eventId: ev.id, userId: me, status } });
  }
  if (status === "registered") await addToEventChat(ev.conversationId, me);
  if (status === "pending") {
    const mods = ev.crew.filter((c) => c.role === "moderator" && c.status === "accepted").map((c) => c.userId);
    await tellPeople(me, [ev.ownerId, ...mods], `asked for a place at your event: ${ev.title}`, ev.code).catch(() => {});
  }
  return ok(await view((await loadEvent(ev.code))!, me, key), 201);
}

async function unregister(ev: FullEvent, me: string) {
  const reg = await myRegistration(ev.id, me);
  if (!reg || (reg.status !== "registered" && reg.status !== "pending")) return fail("You don't have a place at this event.", 404);
  const started = ev.startsAt.getTime() <= Date.now() || statusOf(ev, ev.rooms) !== "upcoming";
  await prisma.eventRegistration.update({ where: { id: reg.id }, data: { status: "cancelled" } });
  let refunded = false;
  if (reg.paidCoins > 0 && !started) refunded = await refundRegistration(reg.id);
  await removeFromEventChat(ev.conversationId, me);
  const out = await view((await loadEvent(ev.code))!, me, null);
  return ok({ ...out, refunded, note: reg.paidCoins > 0 && started ? "The event has started, so tickets can't be refunded." : null });
}

async function people(ev: FullEvent, role: EventRole) {
  if (!manages(role)) return fail("Only the host and moderators can see who's going.", 403);
  const regs = await prisma.eventRegistration.findMany({
    where: { eventId: ev.id },
    orderBy: { createdAt: "asc" },
    include: { user: { select: publicUserSelect } },
    take: 2000,
  });
  return ok({
    people: regs.map((r) => ({ user: serializeUserBrief(r.user), status: r.status, paidCoins: r.paidCoins, refunded: r.refunded, at: r.createdAt.toISOString() })),
  });
}

async function setPerson(ev: FullEvent, me: string, role: EventRole, name: string, body: unknown) {
  if (!manages(role)) return fail("Only the host and moderators can do that.", 403);
  const parsed = z.object({ status: z.enum(["registered", "declined", "removed"]) }).safeParse(body);
  if (!parsed.success) return fail("Pick approve, decline or remove.", 422);
  const user = await prisma.user.findFirst({ where: { username: { equals: name, mode: "insensitive" } }, select: { id: true } });
  if (!user) return fail("That person isn't registered.", 404);
  const reg = await myRegistration(ev.id, user.id);
  if (!reg) return fail("That person isn't registered.", 404);
  const next = parsed.data.status;
  if (next === "registered" && reg.status !== "pending") return fail("Only people waiting for approval can be approved.", 400);
  if (next === "declined" && reg.status !== "pending") return fail("Only people waiting for approval can be declined.", 400);
  if (next === "registered" && ev.capacity) {
    const taken = await prisma.eventRegistration.count({ where: { eventId: ev.id, status: "registered" } });
    if (taken >= ev.capacity) return fail("This event is full.", 409);
  }
  await prisma.eventRegistration.update({ where: { id: reg.id }, data: { status: next } });
  if (next === "registered") {
    await addToEventChat(ev.conversationId, user.id);
    await tellPeople(me, [user.id], `approved your place at: ${ev.title}`, ev.code);
  } else {
    await removeFromEventChat(ev.conversationId, user.id);
    // A removed or declined person gets their coins back unless the host has been paid.
    if (reg.paidCoins > 0 && !ev.paidOutAt) await refundRegistration(reg.id);
    if (next === "removed") {
      for (const r of ev.rooms) {
        if (r.liveStream?.status !== "live") continue;
        await prisma.liveParticipant.updateMany({ where: { liveStreamId: r.liveStream.id, userId: user.id, status: { in: ["accepted", "requested"] } }, data: { status: "left", leftAt: new Date() } });
      }
    }
  }
  return people(ev, role);
}

async function answerCrew(ev: FullEvent, me: string, body: unknown) {
  const parsed = z.object({ accept: z.boolean() }).safeParse(body);
  if (!parsed.success) return fail("Say yes or no.", 422);
  const crew = ev.crew.find((c) => c.userId === me);
  if (!crew) return fail("You weren't asked to help with this event.", 404);
  await prisma.eventCrew.update({ where: { id: crew.id }, data: { status: parsed.data.accept ? "accepted" : "declined" } });
  if (parsed.data.accept) await addToEventChat(ev.conversationId, me, crew.role === "moderator" ? "admin" : "member");
  else await removeFromEventChat(ev.conversationId, me);
  await tellPeople(me, [ev.ownerId], parsed.data.accept ? `will help run your event: ${ev.title}` : `can't help run your event: ${ev.title}`, ev.code);
  return ok(await view((await loadEvent(ev.code))!, me, null));
}

async function startRoom(ev: FullEvent, me: string, role: EventRole, roomId: string) {
  const room = ev.rooms.find((r) => r.id === roomId);
  if (!room) return fail("That room isn't part of this event.", 404);
  if (me !== room.hostId && role !== "owner") return fail("Only the room's host can open it.", 403);
  if (me !== room.hostId) return fail("This room has its own host; they open it from their phone.", 403);
  if (ev.cancelledAt) return fail("This event was cancelled.", 400);
  if (ev.endedAt) return fail("This event has ended.", 400);
  if (ev.startsAt.getTime() - Date.now() > 60 * 60_000) return fail("Rooms can open up to an hour before the start.", 400);
  if (!isAgoraConfigured()) return fail("Live rooms aren't set up yet", 503);

  const include = { user: { select: publicUserSelect } } as const;
  if (room.liveStream?.status === "live") {
    const stream = await prisma.liveStream.findUnique({ where: { id: room.liveStream.id }, include });
    return ok({ stream });
  }
  const other = await prisma.liveStream.findFirst({ where: { userId: me, status: "live" }, select: { id: true } });
  if (other) return fail("End your other LIVE first.", 409);

  const crew = ev.crew.filter((c) => c.status === "accepted" && c.roomId === room.id && c.role !== "moderator");
  const mods = ev.crew.filter((c) => c.status === "accepted" && c.role === "moderator");
  const stream = await prisma.liveStream.create({
    data: {
      userId: me,
      title: `${ev.title} · ${room.name}`.slice(0, 100),
      description: ev.description?.slice(0, 500) ?? null,
      category: ev.category,
      status: "live",
      viewerCount: 0,
      videoProvider: "agora",
      roomType: room.kind,
      commentsOn: true,
      giftsEnabled: true,
      guestsEnabled: ev.audienceSpeak,
      maxGuests: Math.min(8, Math.max(3, crew.length + (ev.audienceSpeak ? 2 : 0))),
      participants: { create: crew.filter((c) => c.userId !== me).map((c) => ({ userId: c.userId, status: "accepted", joinedAt: new Date() })) },
      moderators: { create: [...mods, ...(role === "owner" ? [] : [{ userId: ev.ownerId }])].filter((m) => m.userId !== me).map((m) => ({ userId: m.userId })) },
    },
    include,
  });
  await prisma.eventRoom.update({ where: { id: room.id }, data: { liveStreamId: stream.id } });
  await logLiveEvent(stream.id, "LIVE_STARTED", me, { eventCode: ev.code, room: room.name });
  const wasLive = ev.rooms.some((r) => r.liveStream?.status === "live");
  if (!wasLive) {
    const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id, status: "registered" }, select: { userId: true } });
    await tellPeople(ev.ownerId, regs.map((r) => r.userId), `is live now: ${ev.title}`, ev.code);
  }
  return ok({ stream }, 201);
}

async function presence(ev: FullEvent, me: string, roomId: string) {
  const room = ev.rooms.find((r) => r.id === roomId);
  if (!room || room.liveStream?.status !== "live") return ok({ ok: true });
  const allowed = await mayWatch(ev, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  const now = new Date();
  const row = await prisma.eventAttendance.findUnique({ where: { roomId_userId: { roomId, userId: me } } });
  if (!row) {
    await prisma.eventAttendance.create({ data: { eventId: ev.id, roomId, userId: me, firstAt: now, lastAt: now } }).catch(() => {});
  } else {
    const gap = (now.getTime() - row.lastAt.getTime()) / 1000;
    const add = gap <= 90 ? Math.round(Math.min(gap, 45)) : 0;
    await prisma.eventAttendance.update({ where: { roomId_userId: { roomId, userId: me } }, data: { lastAt: now, seconds: { increment: add } } });
  }
  return ok({ ok: true });
}

async function setReplay(ev: FullEvent, me: string, role: EventRole, roomId: string, body: unknown) {
  if (role !== "owner") return fail("Only the host can add a replay.", 403);
  const room = ev.rooms.find((r) => r.id === roomId);
  if (!room) return fail("That room isn't part of this event.", 404);
  const parsed = z.object({ videoId: z.string().max(64).nullable() }).safeParse(body);
  if (!parsed.success) return fail("Pick one of your videos.", 422);
  if (parsed.data.videoId) {
    const v = await prisma.video.findUnique({ where: { id: parsed.data.videoId }, select: { userId: true, status: true } });
    if (!v || v.userId !== me || v.status === "removed") return fail("Pick one of your own videos.", 422);
    if (v.status === "processing") return fail("That video is still being prepared. Try again in a minute.", 409);
  }
  await prisma.eventRoom.update({ where: { id: room.id }, data: { replayVideoId: parsed.data.videoId } });
  if (parsed.data.videoId && !room.replayVideoId && ev.endedAt) {
    const regs = await prisma.eventRegistration.findMany({ where: { eventId: ev.id, status: "registered" }, select: { userId: true } });
    await tellPeople(me, regs.map((r) => r.userId), `added a replay of: ${ev.title}`, ev.code);
  }
  return ok(await view((await loadEvent(ev.code))!, me, null));
}

async function replayView(ev: FullEvent, me: string | null, roomId: string) {
  const room = ev.rooms.find((r) => r.id === roomId);
  if (!room?.replayVideoId) return fail("This room has no replay.", 404);
  await prisma.eventRoom.update({ where: { id: room.id }, data: { replayViews: { increment: 1 } } });
  void me;
  return ok({ ok: true });
}

async function liveNow(ev: FullEvent, me: string, role: EventRole, roomId: string | null) {
  const allowed = await mayWatch(ev, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  const mod = manages(role);
  const roomFilter = roomId ? { OR: [{ roomId }, { roomId: null }] } : {};
  const [polls, questions] = await Promise.all([
    prisma.eventPoll.findMany({
      where: { eventId: ev.id, ...(mod ? {} : { status: { in: ["open", "closed"] } }), ...roomFilter },
      orderBy: { createdAt: "desc" },
      take: 10,
      include: { votes: { select: { userId: true, option: true } } },
    }),
    prisma.eventQuestion.findMany({
      where: { eventId: ev.id, status: { in: mod ? ["pending", "visible", "answered"] : ["visible", "answered"] }, ...roomFilter },
      orderBy: [{ upvotes: "desc" }, { createdAt: "asc" }],
      take: 100,
      include: { votes: { where: { userId: me }, select: { userId: true } } },
    }),
  ]);
  const askers = await briefs(questions.map((q) => q.userId));
  return ok({
    polls: polls.map((p) => {
      const counts = p.options.map((_, i) => p.votes.filter((v) => v.option === i).length);
      return {
        id: p.id,
        question: p.question,
        options: p.options,
        status: p.status,
        roomId: p.roomId,
        counts,
        total: p.votes.length,
        myVote: p.votes.find((v) => v.userId === me)?.option ?? null,
      };
    }),
    questions: questions.map((q) => ({
      id: q.id,
      text: q.text,
      status: q.status,
      roomId: q.roomId,
      upvotes: q.upvotes,
      upvoted: q.votes.length > 0,
      mine: q.userId === me,
      anonymous: q.anonymous,
      user: q.anonymous && !mod && q.userId !== me ? null : askers.get(q.userId) ?? null,
      at: q.createdAt.toISOString(),
    })),
    canManage: mod,
  });
}

async function newPoll(ev: FullEvent, me: string, role: EventRole, body: unknown) {
  if (!manages(role)) return fail("Only the host and moderators can start polls.", 403);
  if (ev.cancelledAt || ev.endedAt) return fail("This event is over.", 400);
  const parsed = pollSchema.safeParse(body);
  if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Write a question and at least two answers.", 422);
  if (parsed.data.roomId && !ev.rooms.some((r) => r.id === parsed.data.roomId)) return fail("That room isn't part of this event.", 422);
  const count = await prisma.eventPoll.count({ where: { eventId: ev.id } });
  if (count >= MAX_POLLS) return fail(`An event can have up to ${MAX_POLLS} polls.`, 422);
  await prisma.eventPoll.create({ data: { eventId: ev.id, roomId: parsed.data.roomId ?? null, question: parsed.data.question, options: parsed.data.options, createdById: me } });
  return liveNow(ev, me, role, parsed.data.roomId ?? null);
}

async function setPoll(ev: FullEvent, me: string, role: EventRole, id: string, body: unknown) {
  if (!manages(role)) return fail("Only the host and moderators can change polls.", 403);
  const parsed = z.object({ status: z.enum(["open", "closed"]) }).safeParse(body);
  if (!parsed.success) return fail("Open or close the poll.", 422);
  const poll = await prisma.eventPoll.findFirst({ where: { id, eventId: ev.id } });
  if (!poll) return fail("That poll isn't part of this event.", 404);
  await prisma.eventPoll.update({ where: { id }, data: { status: parsed.data.status, closedAt: parsed.data.status === "closed" ? new Date() : null } });
  return liveNow(ev, me, role, null);
}

async function vote(ev: FullEvent, me: string, role: EventRole, id: string, body: unknown) {
  const allowed = await mayWatch(ev, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  const parsed = z.object({ option: z.number().int().min(0).max(MAX_OPTIONS - 1) }).safeParse(body);
  if (!parsed.success) return fail("Pick an answer.", 422);
  const poll = await prisma.eventPoll.findFirst({ where: { id, eventId: ev.id } });
  if (!poll) return fail("That poll isn't part of this event.", 404);
  if (poll.status !== "open") return fail("This poll is closed.", 400);
  if (parsed.data.option >= poll.options.length) return fail("Pick one of the answers.", 422);
  await prisma.eventPollVote.upsert({
    where: { pollId_userId: { pollId: id, userId: me } },
    create: { pollId: id, userId: me, option: parsed.data.option },
    update: { option: parsed.data.option },
  });
  return liveNow(ev, me, role, poll.roomId);
}

async function ask(ev: FullEvent, me: string, role: EventRole, body: unknown) {
  const allowed = await mayWatch(ev, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  if (ev.cancelledAt || ev.endedAt) return fail("This event is over.", 400);
  const parsed = questionSchema.safeParse(body);
  if (!parsed.success) return fail("Write your question.", 422);
  if (parsed.data.roomId && !ev.rooms.some((r) => r.id === parsed.data.roomId)) return fail("That room isn't part of this event.", 422);
  const count = await prisma.eventQuestion.count({ where: { eventId: ev.id } });
  if (count >= MAX_QUESTIONS) return fail("This event has had the most questions it can take.", 422);
  const status = ev.questionsReview && !manages(role) ? "pending" : "visible";
  await prisma.eventQuestion.create({ data: { eventId: ev.id, roomId: parsed.data.roomId ?? null, userId: me, text: parsed.data.text, anonymous: parsed.data.anonymous, status } });
  const out = await liveNow(ev, me, role, parsed.data.roomId ?? null);
  return { ...out, status: 201, body: { ...out.body, sentForReview: status === "pending" } };
}

async function upvote(ev: FullEvent, me: string, role: EventRole, id: string) {
  const allowed = await mayWatch(ev, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  const q = await prisma.eventQuestion.findFirst({ where: { id, eventId: ev.id, status: { in: ["visible", "answered"] } } });
  if (!q) return fail("That question isn't part of this event.", 404);
  if (q.userId === me) return fail("You can't upvote your own question.", 400);
  const had = await prisma.eventQuestionVote.findUnique({ where: { questionId_userId: { questionId: id, userId: me } } });
  if (had) {
    await prisma.$transaction([
      prisma.eventQuestionVote.delete({ where: { questionId_userId: { questionId: id, userId: me } } }),
      prisma.eventQuestion.update({ where: { id }, data: { upvotes: { decrement: 1 } } }),
    ]);
  } else {
    await prisma.$transaction([
      prisma.eventQuestionVote.create({ data: { questionId: id, userId: me } }),
      prisma.eventQuestion.update({ where: { id }, data: { upvotes: { increment: 1 } } }),
    ]);
  }
  return liveNow(ev, me, role, q.roomId);
}

async function setQuestion(ev: FullEvent, me: string, role: EventRole, id: string, body: unknown) {
  const parsed = z.object({ status: z.enum(["visible", "answered", "hidden"]) }).safeParse(body);
  if (!parsed.success) return fail("Show, mark answered or hide.", 422);
  const q = await prisma.eventQuestion.findFirst({ where: { id, eventId: ev.id } });
  if (!q) return fail("That question isn't part of this event.", 404);
  // People can take back their own question; everything else is for the host and moderators.
  const ownHide = q.userId === me && parsed.data.status === "hidden";
  if (!manages(role) && !ownHide) return fail("Only the host and moderators can do that.", 403);
  await prisma.eventQuestion.update({ where: { id }, data: { status: parsed.data.status } });
  return liveNow(ev, me, role, q.roomId);
}

async function stats(ev: FullEvent, role: EventRole) {
  if (!manages(role)) return fail("Only the host and moderators can see the numbers.", 403);
  const [regs, attendance, polls, questions] = await Promise.all([
    prisma.eventRegistration.findMany({ where: { eventId: ev.id }, select: { status: true, paidCoins: true, refunded: true } }),
    prisma.eventAttendance.findMany({ where: { eventId: ev.id }, select: { roomId: true, userId: true, seconds: true } }),
    prisma.eventPoll.findMany({ where: { eventId: ev.id }, include: { _count: { select: { votes: true } } }, orderBy: { createdAt: "asc" } }),
    prisma.eventQuestion.groupBy({ by: ["status"], where: { eventId: ev.id }, _count: { _all: true } }),
  ]);
  const count = (s: string) => regs.filter((r) => r.status === s).length;
  const registered = count("registered");
  const attendees = new Set(attendance.map((a) => a.userId)).size;
  const totalSeconds = attendance.reduce((n, a) => n + a.seconds, 0);
  const sold = regs.filter((r) => r.paidCoins > 0);
  const keptCoins = sold.filter((r) => !r.refunded).reduce((n, r) => n + r.paidCoins, 0);
  const q = (s: string) => questions.find((x) => x.status === s)?._count._all ?? 0;
  return ok({
    stats: {
      registered,
      pending: count("pending"),
      cancelled: count("cancelled"),
      removed: count("removed"),
      capacity: ev.capacity,
      attendees,
      attendanceRate: registered > 0 ? Math.round((Math.min(attendees, registered) / registered) * 100) : null,
      watchMinutes: Math.round(totalSeconds / 60),
      avgMinutes: attendees > 0 ? Math.round(totalSeconds / 60 / attendees) : 0,
      rooms: ev.rooms.map((r) => {
        const rows = attendance.filter((a) => a.roomId === r.id);
        return {
          id: r.id,
          name: r.name,
          ranLive: Boolean(r.liveStream),
          peakViewers: r.liveStream?.peakViewerCount ?? 0,
          totalViewers: r.liveStream?.totalViewers ?? 0,
          chatMessages: r.liveStream?.chatCount ?? 0,
          reactions: r.liveStream?.reactionCount ?? 0,
          giftCoins: r.liveStream?.coinsEarned ?? 0,
          attendees: rows.length,
          watchMinutes: Math.round(rows.reduce((n, a) => n + a.seconds, 0) / 60),
          replayViews: r.replayViews,
        };
      }),
      polls: polls.map((p) => ({ question: p.question, votes: p._count.votes, status: p.status })),
      questions: { asked: questions.reduce((n, x) => n + x._count._all, 0), answered: q("answered"), waiting: q("pending"), hidden: q("hidden") },
      tickets: {
        price: ev.ticketCoins,
        sold: sold.length,
        refunded: sold.filter((r) => r.refunded).length,
        coins: keptCoins,
        diamonds: coinsToDiamonds(keptCoins),
        paidOut: Boolean(ev.paidOutAt),
      },
    },
  });
}

/** For the LIVE room screen: is this LIVE one of an event's rooms? */
async function byRoom(liveStreamId: string, me: string | null) {
  const room = await prisma.eventRoom.findUnique({ where: { liveStreamId }, select: { eventId: true, id: true } });
  if (!room) return ok({ event: null });
  const ev = await prisma.event.findUnique({ where: { id: room.eventId }, select: { code: true } });
  const full = ev ? await loadEvent(ev.code) : null;
  if (!full) return ok({ event: null });
  const allowed = await mayWatch(full, me);
  if (!allowed.ok) return fail(allowed.reason, 403);
  const role = await roleIn(full, me);
  const thisRoom = full.rooms.find((r) => r.id === room.id)!;
  const people = await briefs([thisRoom.hostId, ...full.crew.map((c) => c.userId)]);
  const cameras = [
    { uid: agoraUid(thisRoom.hostId), label: "Main", user: people.get(thisRoom.hostId) ?? null },
    ...full.crew
      .filter((c) => c.status === "accepted" && c.roomId === room.id && c.role !== "moderator")
      .map((c) => ({ uid: agoraUid(c.userId), label: c.label || (c.role === "camera" ? "Camera" : "Speaker"), user: people.get(c.userId) ?? null })),
  ];
  return ok({
    event: {
      code: full.code,
      title: full.title,
      roomId: room.id,
      roomName: thisRoom.name,
      rooms: full.rooms.map((r) => ({ id: r.id, name: r.name, live: r.liveStream?.status === "live", liveStreamId: r.liveStream?.status === "live" ? r.liveStream.id : null })),
      cameras,
      canManage: manages(role),
    },
  });
}

async function onUser(name: string, me: string | null) {
  const owner = await prisma.user.findFirst({ where: { username: { equals: name, mode: "insensitive" } }, select: { id: true } });
  if (!owner) return fail("No such account.", 404);
  const evs = await prisma.event.findMany({
    where: { ownerId: owner.id, cancelledAt: null, endedAt: null, startsAt: { gte: new Date(Date.now() - 12 * 3_600_000) } },
    include: roomsLive,
    orderBy: { startsAt: "asc" },
    take: 20,
  });
  const visible = [];
  for (const e of evs) if ((await canSee(e, me, null)).ok && e.visibility !== "link") visible.push(e);
  return ok({ events: await cards(visible.slice(0, 6)) });
}

export async function eventverse(method: string, path: string[], viewer: Viewer, body: unknown, query: Query = {}): Promise<Reply> {
  const me = viewer?.id ?? null;
  const [a, b, c, d] = path;

  if (!a) {
    if (method === "GET") return list(me, query.tab ?? "upcoming");
    if (method === "POST") return me ? create(me, body) : SIGN_IN();
    return fail("Not found", 404);
  }
  if (a === "on" && b === "user" && c && method === "GET") return onUser(c, me);
  if (a === "room" && b && !c && method === "GET") return me ? byRoom(b, me) : SIGN_IN();

  const ev = await loadEvent(a);
  if (!ev) return NOT_FOUND();

  if (!b && method === "GET") {
    const sight = await canSee(ev, me, query.k);
    if (!sight.ok) return sight.status === 404 ? NOT_FOUND() : fail(sight.reason, sight.status);
    return ok(await view(ev, me, query.k));
  }
  if (!me) return SIGN_IN();
  const sight = await canSee(ev, me, method === "POST" && b === "register" ? (body as { k?: string } | null)?.k ?? query.k : query.k);
  if (!sight.ok && b !== "crew") return sight.status === 404 ? NOT_FOUND() : fail(sight.reason, sight.status);
  const role = await roleIn(ev, me);

  if (!b && method === "PATCH") return edit(ev, me, body);
  if (b === "cancel" && method === "POST") return cancel(ev, me);
  if (b === "end" && method === "POST") return endNow(ev, me);
  if (b === "register" && method === "POST") return register(ev, me, body);
  if (b === "register" && method === "DELETE") return unregister(ev, me);
  if (b === "people" && !c && method === "GET") return people(ev, role);
  if (b === "people" && c && method === "PATCH") return setPerson(ev, me, role, c, body);
  if (b === "crew" && c === "answer" && method === "POST") return answerCrew(ev, me, body);
  if (b === "rooms" && c && d === "start" && method === "POST") return startRoom(ev, me, role, c);
  if (b === "rooms" && c && d === "presence" && method === "POST") return presence(ev, me, c);
  if (b === "rooms" && c && d === "replay" && method === "POST") return setReplay(ev, me, role, c, body);
  if (b === "rooms" && c && d === "replay-view" && method === "POST") return replayView(ev, me, c);
  if (b === "live" && method === "GET") return liveNow(ev, me, role, query.room ?? null);
  if (b === "polls" && !c && method === "POST") return newPoll(ev, me, role, body);
  if (b === "polls" && c && !d && method === "PATCH") return setPoll(ev, me, role, c, body);
  if (b === "polls" && c && d === "vote" && method === "POST") return vote(ev, me, role, c, body);
  if (b === "questions" && !c && method === "POST") return ask(ev, me, role, body);
  if (b === "questions" && c && d === "upvote" && method === "POST") return upvote(ev, me, role, c);
  if (b === "questions" && c && !d && method === "PATCH") return setQuestion(ev, me, role, c, body);
  if (b === "stats" && method === "GET") return stats(ev, role);
  return fail("Not found", 404);
}
