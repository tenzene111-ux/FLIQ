import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { DEFAULT_CLUB_NAME, FAN_RULES, HEART_ME, fanDay, fanLevel, isPaused, pausedBefore, pointsForLevel } from "./fan-club.js";
import { blockedMessage, moderateText } from "./moderation.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";

// Fan Clubs (/api/fan-club/...). Shared by the website and the AWS API.
//   GET    /fan-club/mine               the clubs I'm in
//   GET    /fan-club/u/:username        a creator's club: its top members, my level and today's tasks
//   PATCH  /fan-club                    { name?, enabled? } my own club's settings
//   DELETE /fan-club/u/:username        leave a club (the level is lost)
//   DELETE /fan-club/members/:username  take someone out of my club
// Joining is sending the Heart Me gift in a LIVE (see fan-club.ts).

const TOP_MEMBERS = 50;
const settingsSchema = z.object({ name: z.string().trim().min(1).max(12).optional(), enabled: z.boolean().optional() });

export function fanClubRateLimit(method: string, userId: string) {
  return method === "GET" ? null : { bucket: `fan-club:${userId}`, limit: 30, windowMs: 60_000 };
}

type MemberRow = { points: number; lastPointsAt: Date; joinedAt: Date; dayKey: string; dayWatch: number; dayChat: number };

function membership(m: MemberRow, before: Date | null) {
  const level = fanLevel(m.points);
  const today = m.dayKey === fanDay();
  return {
    level,
    points: m.points,
    levelPoints: pointsForLevel(level),
    nextLevelPoints: level < FAN_RULES.maxLevel ? pointsForLevel(level + 1) : null,
    paused: isPaused(m, before),
    joinedAt: m.joinedAt,
    today: { watched: today ? m.dayWatch : 0, comments: today ? m.dayChat : 0 },
  };
}

const RULES = {
  watchPoints: FAN_RULES.watchPoints,
  watchMinutesPerDay: FAN_RULES.watchMinutesPerDay,
  chatPoints: FAN_RULES.chatPoints,
  chatsPerDay: FAN_RULES.chatsPerDay,
  giftPointsPerCoin: FAN_RULES.giftPointsPerCoin,
  pauseAfterDays: FAN_RULES.pauseAfterDays,
};

async function clubView(username: string, me: string): Promise<Reply> {
  const host = await prisma.user.findUnique({ where: { username: username.toLowerCase() }, select: { ...publicUserSelect, status: true } });
  if (!host || (host.status !== "active" && host.id !== me)) return fail("User not found", 404);
  const isHost = host.id === me;
  const [block, club, follow, joinGift] = await Promise.all([
    prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: me, blockedId: host.id }, { blockerId: host.id, blockedId: me }] },
      select: { id: true },
    }),
    prisma.fanClub.findUnique({ where: { hostId: host.id } }),
    prisma.follow.findUnique({ where: { followerId_followingId: { followerId: me, followingId: host.id } }, select: { status: true } }),
    prisma.gift.findUnique({ where: { id: HEART_ME.id }, select: { id: true, name: true, emoji: true, iconUrl: true, coinCost: true, active: true } }),
  ]);
  if (block || (club && !club.enabled && !isHost)) return fail("This Fan Club isn't available", 404);
  const [memberCount, members, mine, before] = club
    ? await Promise.all([
        prisma.fanClubMember.count({ where: { clubId: club.id } }),
        prisma.fanClubMember.findMany({
          where: { clubId: club.id, user: { status: "active" } },
          orderBy: [{ points: "desc" }, { joinedAt: "asc" }],
          take: TOP_MEMBERS,
          include: { user: { select: publicUserSelect } },
        }),
        prisma.fanClubMember.findUnique({ where: { clubId_userId: { clubId: club.id, userId: me } } }),
        pausedBefore(host.id),
      ])
    : [0, [], null, null];
  return ok({
    club: { name: club?.name ?? DEFAULT_CLUB_NAME, enabled: club?.enabled ?? true, memberCount, host: serializeUserBrief(host), isHost },
    followStatus: follow?.status ?? "none",
    joinGift: joinGift?.active ? { id: joinGift.id, name: joinGift.name, emoji: joinGift.emoji, iconUrl: joinGift.iconUrl, coinCost: joinGift.coinCost } : null,
    rules: RULES,
    me: mine ? membership(mine, before) : null,
    members: members.map((m) => ({ user: serializeUserBrief(m.user), level: fanLevel(m.points), points: m.points, paused: isPaused(m, before) })),
  });
}

export async function fanClubs(method: string, path: string[], me: string, body: unknown): Promise<Reply> {
  if (method === "GET" && path.length === 1 && path[0] === "mine") {
    const rows = await prisma.fanClubMember.findMany({
      where: { userId: me, club: { enabled: true, host: { status: "active" } } },
      orderBy: { points: "desc" },
      take: 200,
      include: { club: { select: { name: true, host: { select: publicUserSelect } } } },
    });
    const clubs = await Promise.all(
      rows.map(async (m) => ({ name: m.club.name, host: serializeUserBrief(m.club.host), me: membership(m, await pausedBefore(m.club.host.id)) }))
    );
    return ok({ clubs });
  }

  if (path.length === 2 && path[0] === "u") {
    if (method === "GET") return clubView(path[1], me);
    if (method === "DELETE") {
      await prisma.fanClubMember.deleteMany({ where: { userId: me, club: { host: { username: path[1].toLowerCase() } } } });
      return ok({ ok: true });
    }
  }

  if (method === "DELETE" && path.length === 2 && path[0] === "members") {
    await prisma.fanClubMember.deleteMany({ where: { club: { hostId: me }, user: { username: path[1].toLowerCase() } } });
    return ok({ ok: true });
  }

  if (method === "PATCH" && path.length === 0) {
    const parsed = settingsSchema.safeParse(body);
    if (!parsed.success) return fail("Give your Fan Club a name of up to 12 letters", 422);
    if (parsed.data.name) {
      const verdict = await moderateText(parsed.data.name);
      if (verdict.verdict === "block") return fail(blockedMessage(verdict), 422);
    }
    const club = await prisma.fanClub.upsert({
      where: { hostId: me },
      create: { hostId: me, ...parsed.data },
      update: parsed.data,
      select: { name: true, enabled: true },
    });
    return ok({ club });
  }

  return fail("Not found", 404);
}
