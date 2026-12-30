import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { moderateText } from "./moderation.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import {
  APPROX_RADIUS_M,
  APPROX_STEP,
  BLUR_STEP,
  DURATIONS,
  KINDS,
  MAX_ACTIVE,
  MAX_FOR_ONE_PERSON,
  MAX_PER_DAY,
  MAX_SPEED_KMH,
  OPEN_SLACK_M,
  PLACE_ACCURACY_M,
  REPORTS_TO_HIDE,
  SEARCH_RADIUS_M,
  SHOW_DELAY_MIN,
  VISIBILITY,
  bearingDeg,
  box,
  distanceM,
  newCode,
  roughDistance,
  snap,
  validPoint,
  zoneAt,
} from "./spot.js";

// FLIQ SPOT requests, answered the same way by the website and the AWS API.
//   GET    /spot/settings                 your location settings
//   PATCH  /spot/settings { approximate?, peopleSpots? }
//   GET    /spot/nearby?lat=&lng=         spots around you (blurred positions)
//   GET    /spot/mine                     spots you left
//   POST   /spot { kind, text?, videoId?, lat, lng, accuracyM, radiusM?, visibility, people?, duration }
//   GET    /spot/:code?lat=&lng=          one spot (content only once you've found it)
//   POST   /spot/:code/open { lat, lng, accuracyM }   open it when you're there
//   DELETE /spot/:code
//   POST   /spot/:code/report { reason }
//   GET|POST /spot/zones, DELETE /spot/zones/:id     no-spot zones (team only)

export type Viewer = { id: string; isAdmin: boolean } | null;
type Query = { lat?: string | null; lng?: string | null; approx?: string | null };

export function spotRateLimit(method: string, path: string[], userId: string) {
  if (path[0] === "nearby") return { bucket: `spot:near:${userId}`, limit: 30, windowMs: 60_000 };
  if (method === "POST" && path.length === 0) return { bucket: `spot:new:${userId}`, limit: 10, windowMs: 60_000 };
  if (path[1] === "open") return { bucket: `spot:open:${userId}`, limit: 30, windowMs: 60_000 };
  if (path[1] === "report") return { bucket: `spot:report:${userId}`, limit: 20, windowMs: 3_600_000 };
  if (method !== "GET") return { bucket: `spot:write:${userId}`, limit: 60, windowMs: 60_000 };
  return null;
}

const NOT_FOUND = () => fail("This spot doesn't exist, or it isn't shared with you.", 404);
const REPORT_REASONS = ["harassment", "stalking", "spam", "sexual", "violence", "hate", "dangerous", "other"] as const;

const include = { user: { select: publicUserSelect }, video: { select: { id: true, thumbnailUrl: true, caption: true } } } as const;
type Full = NonNullable<Awaited<ReturnType<typeof findSpot>>>;
const findSpot = (code: string) => prisma.spot.findUnique({ where: { code: code.toUpperCase() }, include });

async function settingsOf(userId: string) {
  return prisma.spotSettings.upsert({ where: { userId }, create: { userId }, update: {} });
}

/** Who is blocked either way, and who follows whom, for a set of spot makers. */
async function relations(me: string, owners: string[]) {
  const ids = [...new Set(owners.filter((o) => o !== me))];
  if (!ids.length) return { blocked: new Set<string>(), iFollow: new Set<string>(), followsMe: new Set<string>() };
  const [blocks, mine, theirs] = await Promise.all([
    prisma.blockedUser.findMany({
      where: { OR: [{ blockerId: me, blockedId: { in: ids } }, { blockedId: me, blockerId: { in: ids } }] },
      select: { blockerId: true, blockedId: true },
    }),
    prisma.follow.findMany({ where: { followerId: me, followingId: { in: ids }, status: "accepted" }, select: { followingId: true } }),
    prisma.follow.findMany({ where: { followingId: me, followerId: { in: ids }, status: "accepted" }, select: { followerId: true } }),
  ]);
  return {
    blocked: new Set(blocks.map((b) => (b.blockerId === me ? b.blockedId : b.blockerId))),
    iFollow: new Set(mine.map((f) => f.followingId)),
    followsMe: new Set(theirs.map((f) => f.followerId)),
  };
}

type Rel = Awaited<ReturnType<typeof relations>>;
function maySee(s: { userId: string; visibility: string; peopleIds: string[]; hidden: boolean; visibleFrom: Date; expiresAt: Date | null }, me: string, rel: Rel) {
  if (s.userId === me) return true;
  if (s.hidden || rel.blocked.has(s.userId)) return false;
  const now = new Date();
  if (s.visibleFrom > now || (s.expiresAt && s.expiresAt <= now)) return false;
  switch (s.visibility) {
    case "public":
      return true;
    case "followers":
      return rel.iFollow.has(s.userId);
    case "mutuals":
      return rel.iFollow.has(s.userId) && rel.followsMe.has(s.userId);
    case "people":
      return s.peopleIds.includes(me);
    default:
      return false;
  }
}

function view(s: Full, me: string, from: { lat: number; lng: number; precise: boolean } | null, found: boolean) {
  const mine = s.userId === me;
  // Others get a blurred position; the content stays locked until found.
  const lat = mine ? s.lat : snap(s.lat, BLUR_STEP);
  const lng = mine ? s.lng : snap(s.lng, BLUR_STEP);
  const d = from ? distanceM(from.lat, from.lng, s.lat, s.lng) : null;
  const open = mine || found;
  return {
    code: s.code,
    kind: s.kind,
    mine,
    owner: serializeUserBrief(s.user),
    lat,
    lng,
    radiusM: s.radiusM,
    visibility: s.visibility,
    expiresAt: s.expiresAt,
    // Rounded, so a distance can't pinpoint a spot (or the person searching).
    distance: d === null ? null : roughDistance(d),
    distanceM: d === null ? null : Math.round(d / 50) * 50,
    bearing: from ? Math.round(bearingDeg(from.lat, from.lng, lat, lng)) : null,
    canOpen: Boolean(from?.precise && d !== null && d <= s.radiusM + OPEN_SLACK_M),
    found,
    finds: mine ? s.finds : undefined,
    people: mine ? s.peopleIds.length : undefined,
    text: open ? s.text : null,
    video: open && s.video ? { id: s.video.id, thumbnailUrl: s.video.thumbnailUrl, caption: s.video.caption } : null,
    createdAt: mine ? s.createdAt : undefined,
  };
}

function point(q: Query) {
  const lat = Number(q.lat);
  const lng = Number(q.lng);
  return q.lat != null && q.lng != null && validPoint(lat, lng) ? { lat, lng } : null;
}

async function nearby(me: string, q: Query): Promise<Reply> {
  const p = point(q);
  if (!p) return fail("Send your location (lat and lng) to see spots near you.", 400);
  const settings = await settingsOf(me);
  const approx = settings.approximate || q.approx === "1";
  const at = approx ? { lat: snap(p.lat, APPROX_STEP), lng: snap(p.lng, APPROX_STEP) } : p;
  const radius = approx ? APPROX_RADIUS_M : SEARCH_RADIUS_M;

  // Refuse impossible jumps between searches: that's someone scanning the map.
  const rough = { lat: snap(p.lat, APPROX_STEP), lng: snap(p.lng, APPROX_STEP) };
  if (settings.lastAt && settings.lastLat != null && settings.lastLng != null) {
    const km = distanceM(settings.lastLat, settings.lastLng, rough.lat, rough.lng) / 1000;
    const hours = Math.max(60_000, Date.now() - settings.lastAt.getTime()) / 3_600_000;
    if (km > 20 && km / hours > MAX_SPEED_KMH) {
      return fail("Your location jumped too far, too fast. Try again in a little while.", 429);
    }
  }
  await prisma.spotSettings.update({ where: { userId: me }, data: { lastLat: rough.lat, lastLng: rough.lng, lastAt: new Date() } });

  const rows = await prisma.spot.findMany({
    where: { ...box(at.lat, at.lng, radius), OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] },
    include,
    take: 400,
    orderBy: { createdAt: "desc" },
  });
  const rel = await relations(me, rows.map((r) => r.userId));
  const seen = rows.filter((s) => maySee(s, me, rel) && distanceM(at.lat, at.lng, s.lat, s.lng) <= radius);
  const found = new Set(
    (await prisma.spotFind.findMany({ where: { userId: me, spotId: { in: seen.map((s) => s.id) } }, select: { spotId: true } })).map((f) => f.spotId),
  );
  const from = { ...at, precise: !approx };
  const spots = seen
    .map((s) => view(s, me, from, found.has(s.id)))
    .sort((a, b) => (a.distanceM ?? 0) - (b.distanceM ?? 0))
    .slice(0, 100);
  return ok({ spots, approximate: approx, radiusM: radius });
}

const placeSchema = z.object({
  kind: z.enum(KINDS),
  text: z.string().trim().max(500).optional(),
  videoId: z.string().max(40).optional(),
  lat: z.number(),
  lng: z.number(),
  accuracyM: z.number().min(0).max(100_000),
  radiusM: z.number().int().min(25).max(200).default(50),
  visibility: z.enum(VISIBILITY).default("public"),
  people: z.array(z.string().trim().min(1).max(40)).max(10).default([]),
  duration: z.enum(Object.keys(DURATIONS) as [keyof typeof DURATIONS, ...(keyof typeof DURATIONS)[]]).default("24h"),
});

async function place(me: string, body: unknown): Promise<Reply> {
  const p = placeSchema.safeParse(body);
  if (!p.success) return fail(p.error.issues[0]?.message ?? "Check the spot's details.", 400);
  const b = p.data;
  if (!validPoint(b.lat, b.lng)) return fail("That isn't a real place.", 400);
  const settings = await settingsOf(me);
  if (settings.approximate) return fail("Turn off approximate location to leave a spot: it goes exactly where you are standing.", 403);
  if (b.accuracyM > PLACE_ACCURACY_M) return fail(`Your phone's location is too rough (about ${Math.round(b.accuracyM)} m). Step outside or wait a moment, then try again.`, 422);
  const zone = await zoneAt(b.lat, b.lng);
  if (zone) return fail(`Spots can't be left here (${zone.name}).`, 422);

  const dayAgo = new Date(Date.now() - 86_400_000);
  const [today, active] = await Promise.all([
    prisma.spot.count({ where: { userId: me, createdAt: { gte: dayAgo } } }),
    prisma.spot.count({ where: { userId: me, OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] } }),
  ]);
  if (today >= MAX_PER_DAY) return fail(`You can leave ${MAX_PER_DAY} spots a day. Try again tomorrow.`, 429);
  if (active >= MAX_ACTIVE) return fail(`You have ${MAX_ACTIVE} spots out already. Delete some first.`, 429);

  let text: string | null = null;
  let videoId: string | null = null;
  if (b.kind === "message") {
    if (!b.text) return fail("Write a message for the spot.", 400);
    // Stricter than posts: anything the check flags is refused, because a
    // spot sits at a real place where someone may be standing.
    const v = await moderateText(b.text);
    if (v.verdict !== "allow") return fail("This goes against our Community Guidelines, so it wasn't left.", 422);
    text = b.text;
  } else {
    const video = b.videoId ? await prisma.video.findUnique({ where: { id: b.videoId }, select: { userId: true, status: true, privacy: true } }) : null;
    if (!video || video.userId !== me || video.status !== "published") return fail("Pick one of your own posted videos.", 400);
    if (video.privacy === "onlyMe" && b.visibility !== "private") return fail("That video is private. Pick another, or keep the spot just for you.", 400);
    videoId = b.videoId!;
    text = b.text ? b.text : null;
    if (text) {
      const v = await moderateText(text);
      if (v.verdict === "block") return fail("This goes against our Community Guidelines, so it wasn't left.", 422);
    }
  }

  let peopleIds: string[] = [];
  if (b.visibility === "people") {
    if (!b.people.length) return fail("Choose who this spot is for.", 400);
    const names = [...new Set(b.people.map((n) => n.replace(/^@/, "").toLowerCase()))];
    const users = await prisma.user.findMany({
      where: { username: { in: names, mode: "insensitive" }, status: "active" },
      select: { id: true, username: true, spotSettings: { select: { peopleSpots: true } } },
    });
    if (users.length !== names.length) return fail("Some of those usernames weren't found.", 400);
    const rel = await relations(me, users.map((u) => u.id));
    for (const u of users) {
      if (u.id === me) return fail("Use 'Only me' for a spot just for yourself.", 400);
      // Only people who follow each other with you, and who allow it.
      if (rel.blocked.has(u.id) || !rel.iFollow.has(u.id) || !rel.followsMe.has(u.id)) {
        return fail(`You can only leave spots for people who follow each other with you (@${u.username} doesn't).`, 403);
      }
      if (u.spotSettings?.peopleSpots === "nobody") return fail(`@${u.username} doesn't accept spots left just for them.`, 403);
      const already = await prisma.spot.count({
        where: { userId: me, peopleIds: { has: u.id }, OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] },
      });
      if (already >= MAX_FOR_ONE_PERSON) return fail(`You already have ${MAX_FOR_ONE_PERSON} spots out for @${u.username}.`, 429);
    }
    peopleIds = users.map((u) => u.id);
  }

  const hours = DURATIONS[b.duration];
  const now = Date.now();
  const s = await prisma.spot.create({
    data: {
      code: newCode(),
      userId: me,
      kind: b.kind,
      text,
      videoId,
      lat: b.lat,
      lng: b.lng,
      radiusM: b.radiusM,
      visibility: b.visibility,
      peopleIds,
      expiresAt: hours === null ? null : new Date(now + hours * 3_600_000),
      visibleFrom: b.visibility === "private" ? new Date(now) : new Date(now + SHOW_DELAY_MIN() * 60_000),
    },
    include,
  });
  if (peopleIds.length) {
    await prisma.notification.createMany({
      data: peopleIds.map((recipientId) => ({
        recipientId,
        actorId: me,
        type: "spot",
        commentText: `left a spot just for you. Look for it in SPOT. [s:${s.code}]`,
      })),
    });
  }
  return ok({ spot: view(s, me, null, false), showsAt: s.visibleFrom }, 201);
}

async function report(me: string, s: Full, body: unknown): Promise<Reply> {
  if (s.userId === me) return fail("You can delete your own spot instead.", 400);
  const p = z.object({ reason: z.enum(REPORT_REASONS), details: z.string().trim().max(500).optional() }).safeParse(body);
  if (!p.success) return fail("Choose a reason.", 400);
  const before = await prisma.spotReport.findUnique({ where: { spotId_userId: { spotId: s.id, userId: me } } });
  if (before) return ok({ reported: true });
  await prisma.spotReport.create({ data: { spotId: s.id, userId: me, reason: p.data.reason } });
  await prisma.report.create({
    data: {
      reporterId: me,
      reportedUserId: s.userId,
      targetType: "user",
      reason: p.data.reason === "stalking" ? "harassment" : p.data.reason,
      severity: p.data.reason === "stalking" || p.data.reason === "harassment" ? 3 : 1,
      details: `FLIQ SPOT ${s.code} (${p.data.reason})${p.data.details ? `: ${p.data.details}` : ""}`,
    },
  });
  const updated = await prisma.spot.update({ where: { id: s.id }, data: { reports: { increment: 1 } } });
  if (updated.reports >= REPORTS_TO_HIDE && !updated.hidden) await prisma.spot.update({ where: { id: s.id }, data: { hidden: true } });
  return ok({ reported: true });
}

async function zones(method: string, viewer: Viewer, id: string | undefined, body: unknown): Promise<Reply> {
  if (!viewer?.isAdmin) return fail("Only the FLIQ team can manage no-spot zones.", 403);
  if (method === "GET" && !id) return ok({ zones: await prisma.spotZone.findMany({ orderBy: { createdAt: "desc" } }) });
  if (method === "POST" && !id) {
    const p = z.object({ name: z.string().trim().min(2).max(80), lat: z.number(), lng: z.number(), radiusM: z.number().int().min(20).max(5000) }).safeParse(body);
    if (!p.success || !validPoint(p.data.lat, p.data.lng)) return fail("Give the zone a name, a place and a radius (20 m to 5 km).", 400);
    const zone = await prisma.spotZone.create({ data: p.data });
    // Spots already inside the new zone are taken down.
    const inside = await prisma.spot.findMany({ where: box(zone.lat, zone.lng, zone.radiusM), select: { id: true, lat: true, lng: true } });
    const ids = inside.filter((s) => distanceM(zone.lat, zone.lng, s.lat, s.lng) <= zone.radiusM).map((s) => s.id);
    if (ids.length) await prisma.spot.deleteMany({ where: { id: { in: ids } } });
    return ok({ zone, removedSpots: ids.length }, 201);
  }
  if (method === "DELETE" && id) {
    await prisma.spotZone.deleteMany({ where: { id } });
    return ok({ deleted: true });
  }
  return fail("Not found", 404);
}

export async function spot(method: string, path: string[], viewer: Viewer, body: unknown, query: Query = {}): Promise<Reply> {
  if (!viewer) return fail("Sign in to use FLIQ SPOT.", 401);
  const me = viewer.id;
  const [a, b, c] = path;

  if (a === "zones") return zones(method, viewer, b, body);
  if (a === "settings" && !b) {
    if (method === "GET") {
      const s = await settingsOf(me);
      return ok({ settings: { approximate: s.approximate, peopleSpots: s.peopleSpots } });
    }
    if (method === "PATCH") {
      const p = z.object({ approximate: z.boolean().optional(), peopleSpots: z.enum(["mutuals", "nobody"]).optional() }).safeParse(body);
      if (!p.success) return fail("Check your settings.", 400);
      await settingsOf(me);
      const s = await prisma.spotSettings.update({ where: { userId: me }, data: p.data });
      return ok({ settings: { approximate: s.approximate, peopleSpots: s.peopleSpots } });
    }
  }
  if (a === "nearby" && !b && method === "GET") return nearby(me, query);
  if (a === "mine" && !b && method === "GET") {
    const rows = await prisma.spot.findMany({ where: { userId: me }, include, orderBy: { createdAt: "desc" }, take: 200 });
    return ok({ spots: rows.map((s) => view(s, me, null, true)) });
  }
  if (!a && method === "POST") return place(me, body);
  if (!a) return fail("Not found", 404);

  const s = await findSpot(a);
  if (!s) return NOT_FOUND();
  const rel = await relations(me, [s.userId]);
  if (!maySee(s, me, rel) && !viewer.isAdmin) return NOT_FOUND();
  const found = s.userId === me || Boolean(await prisma.spotFind.findUnique({ where: { spotId_userId: { spotId: s.id, userId: me } } }));

  if (!b && method === "GET") {
    const p = point(query);
    const settings = await settingsOf(me);
    const from = p ? (settings.approximate ? { lat: snap(p.lat, APPROX_STEP), lng: snap(p.lng, APPROX_STEP), precise: false } : { ...p, precise: true }) : null;
    return ok({ spot: view(s, me, from, found) });
  }
  if (!b && method === "DELETE") {
    if (s.userId !== me && !viewer.isAdmin) return NOT_FOUND();
    await prisma.spot.delete({ where: { id: s.id } });
    return ok({ deleted: true });
  }
  if (b === "open" && !c && method === "POST") {
    if (s.userId === me) return ok({ spot: view(s, me, null, true) });
    const settings = await settingsOf(me);
    if (settings.approximate) return fail("Turn off approximate location to open spots: you need to be right there.", 403);
    const p = z.object({ lat: z.number(), lng: z.number(), accuracyM: z.number().min(0) }).safeParse(body);
    if (!p.success || !validPoint(p.data.lat, p.data.lng)) return fail("Send your location to open this spot.", 400);
    if (p.data.accuracyM > PLACE_ACCURACY_M) return fail("Your phone's location is too rough right now. Step outside or wait a moment.", 422);
    const d = distanceM(p.data.lat, p.data.lng, s.lat, s.lng);
    if (d > s.radiusM + Math.min(p.data.accuracyM, OPEN_SLACK_M)) {
      return fail(`Get closer to open it: it opens within ${s.radiusM} m and you're ${roughDistance(d)} away.`, 403);
    }
    if (!found) {
      await prisma.spotFind.create({ data: { spotId: s.id, userId: me } });
      await prisma.spot.update({ where: { id: s.id }, data: { finds: { increment: 1 } } });
    }
    return ok({ spot: view(s, me, { ...p.data, precise: true }, true) });
  }
  if (b === "report" && !c && method === "POST") return report(me, s, body);
  return fail("Not found", 404);
}
