import type { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { pushLiveEvent } from "./live-chat.js";

// LIVE Fan Clubs, like TikTok's. Sending a creator the Heart Me gift joins
// their club. Members earn points by watching the LIVE, commenting and
// sending gifts; points raise their level, and the level shows as a badge
// next to their name in the creator's LIVEs. A membership pauses (no badge)
// when the member earned nothing in the 7 days after one of the creator's
// LIVEs, and comes back with the next point. TikTok doesn't publish its
// numbers, so the ones here are FLIQ's own.

export const HEART_ME = { id: "heart-me", name: "Heart Me", emoji: "💗", coinCost: 1 };
export const DEFAULT_CLUB_NAME = "Fan Club";

export const FAN_RULES = {
  watchPoints: 2, // each minute watched
  watchMinutesPerDay: 30,
  chatPoints: 5, // each comment
  chatsPerDay: 5,
  giftPointsPerCoin: 1,
  pauseAfterDays: 7,
  maxLevel: 50,
};

/** Points needed to reach a level: 0, 100, 300, 600, 1000... */
export const pointsForLevel = (level: number) => 50 * (level - 1) * level;

export function fanLevel(points: number) {
  let level = 1;
  while (level < FAN_RULES.maxLevel && points >= pointsForLevel(level + 1)) level++;
  return level;
}

/** Days start at midnight in Bhutan (UTC+6), where most of FLIQ's people are. */
export const fanDay = (now = new Date()) => new Date(now.getTime() + 6 * 3_600_000).toISOString().slice(0, 10);

export type FanResult = { club: string; level: number; joined: boolean; levelUp: boolean };

/**
 * Members whose last point is older than this are paused: the start of the
 * creator's latest LIVE that is at least 7 days old.
 */
export async function pausedBefore(hostId: string): Promise<Date | null> {
  const old = await prisma.liveStream.findFirst({
    where: {
      userId: hostId,
      status: { in: ["live", "ended"] },
      startedAt: { lte: new Date(Date.now() - FAN_RULES.pauseAfterDays * 86_400_000) },
    },
    orderBy: { startedAt: "desc" },
    select: { startedAt: true },
  });
  return old?.startedAt ?? null;
}

export const isPaused = (m: { lastPointsAt: Date }, before: Date | null) => Boolean(before && m.lastPointsAt < before);

async function findMember(hostId: string, userId: string) {
  return prisma.fanClubMember.findFirst({ where: { userId, club: { hostId, enabled: true } }, include: { club: { select: { name: true } } } });
}

/** The badge to show next to someone who just came in, if they're an active member. */
export async function fanBadge(hostId: string, userId: string): Promise<{ fanLevel?: number; fanClub?: string }> {
  const m = await findMember(hostId, userId);
  if (!m || isPaused(m, await pausedBefore(hostId))) return {};
  return { fanLevel: fanLevel(m.points), fanClub: m.club.name };
}

/**
 * A gift's part in the Fan Club, inside the gift's own transaction, so paying
 * for Heart Me and joining happen together or not at all.
 */
export async function giftToFanClub(tx: Prisma.TransactionClient, hostId: string, userId: string, giftId: string, coins: number): Promise<FanResult | null> {
  let club = await tx.fanClub.findUnique({ where: { hostId }, select: { id: true, name: true, enabled: true } });
  if (club && !club.enabled) return null;
  let member = club ? await tx.fanClubMember.findUnique({ where: { clubId_userId: { clubId: club.id, userId } }, select: { id: true } }) : null;
  const joined = !member;
  if (!member) {
    if (giftId !== HEART_ME.id) return null;
    const block = await tx.blockedUser.findFirst({
      where: { OR: [{ blockerId: hostId, blockedId: userId }, { blockerId: userId, blockedId: hostId }] },
      select: { id: true },
    });
    if (block) return null;
    club ??= await tx.fanClub.upsert({ where: { hostId }, create: { hostId }, update: {}, select: { id: true, name: true, enabled: true } });
    member = await tx.fanClubMember.upsert({ where: { clubId_userId: { clubId: club.id, userId } }, create: { clubId: club.id, userId }, update: {}, select: { id: true } });
  }
  const gained = coins * FAN_RULES.giftPointsPerCoin;
  const { points } = await tx.fanClubMember.update({
    where: { id: member.id },
    data: { points: { increment: gained }, lastPointsAt: new Date() },
    select: { points: true },
  });
  const level = fanLevel(points);
  return { club: club!.name, level, joined, levelUp: level > fanLevel(points - gained) };
}

/** Counts a comment for a member, up to the day's limit. Null for everyone else. */
export async function commentToFanClub(hostId: string, userId: string): Promise<FanResult | null> {
  const m = await findMember(hostId, userId);
  if (!m) return null;
  const today = fanDay();
  const done = m.dayKey === today ? m.dayChat : 0;
  if (done < FAN_RULES.chatsPerDay) {
    // Only if nothing changed meanwhile, so two at once can't pass the limit.
    const { count } = await prisma.fanClubMember.updateMany({
      where: { id: m.id, dayKey: m.dayKey, dayChat: m.dayChat },
      data: {
        points: { increment: FAN_RULES.chatPoints },
        lastPointsAt: new Date(),
        dayKey: today,
        dayChat: done + 1,
        ...(m.dayKey === today ? {} : { dayWatch: 0 }),
      },
    });
    if (count) {
      const level = fanLevel(m.points + FAN_RULES.chatPoints);
      return { club: m.club.name, level, joined: false, levelUp: level > fanLevel(m.points) };
    }
  }
  return { club: m.club.name, level: fanLevel(m.points), joined: false, levelUp: false };
}

type Member = NonNullable<Awaited<ReturnType<typeof findMember>>>;

/**
 * Called while a member watches (the apps ask for the room every few
 * seconds): every full minute counts once, up to the day's limit.
 */
async function watchToFanClub(m: Member): Promise<FanResult | null> {
  const now = Date.now();
  const since = m.lastWatchAt ? now - m.lastWatchAt.getTime() : Infinity;
  if (since < 60_000) return null;
  const today = fanDay();
  const done = m.dayKey === today ? m.dayWatch : 0;
  // After a gap they've only just come back; the minute starts now.
  const counts = since < 120_000 && done < FAN_RULES.watchMinutesPerDay;
  const { count } = await prisma.fanClubMember.updateMany({
    where: { id: m.id, lastWatchAt: m.lastWatchAt, dayKey: m.dayKey },
    data: {
      lastWatchAt: new Date(now),
      ...(counts
        ? {
            points: { increment: FAN_RULES.watchPoints },
            lastPointsAt: new Date(now),
            dayKey: today,
            dayWatch: done + 1,
            ...(m.dayKey === today ? {} : { dayChat: 0 }),
          }
        : {}),
    },
  });
  if (!count || !counts) return null;
  const level = fanLevel(m.points + FAN_RULES.watchPoints);
  return { club: m.club.name, level, joined: false, levelUp: level > fanLevel(m.points) };
}

type Person = { id: string; username: string; avatarUrl: string | null };

/** Tells the room that someone joined the club or reached a new level. */
export async function announceFan(liveStreamId: string, user: Person, r: FanResult | null) {
  if (!r || (!r.joined && !r.levelUp)) return;
  await pushLiveEvent(liveStreamId, {
    type: "fan",
    userId: user.id,
    username: user.username,
    avatarUrl: user.avatarUrl,
    text: r.joined ? `joined ${r.club}` : `reached level ${r.level} in ${r.club}`,
    fanLevel: r.level,
    fanClub: r.club,
  });
}

/** Where a viewer stands with the host's club, for the room they're watching. */
export async function fanClubInRoom(stream: { id: string; userId: string; status: string }, viewer: Person) {
  if (viewer.id === stream.userId) return null;
  const m = await findMember(stream.userId, viewer.id);
  if (!m) return null;
  const watched = stream.status === "live" ? await watchToFanClub(m) : null;
  await announceFan(stream.id, viewer, watched);
  return { level: watched?.level ?? fanLevel(m.points), paused: watched ? false : isPaused(m, await pausedBefore(stream.userId)) };
}
