// FLIQ SPOT: messages and videos left at real places.
//
// Safety comes first, because a location feature can be used to follow people:
// - Spots are placed only where the maker is standing (no dropping one at
//   someone's house from far away), never inside the team's no-spot zones.
// - Shared spots appear after a delay, so a spot never says where its maker is
//   right now.
// - Other people get a blurred position (about 50 m) and a rounded distance.
//   The content opens only when they are really there.
// - Approximate mode (on by default) rounds your position to about 1 km before
//   it is used; in that mode you can browse but not open spots.
// - Makers see how many people found a spot, never who or when.
// - "Just for them" spots go only to people who follow each other with you and
//   who allow it; blocked people never see each other's spots.
// - Searches are limited in size and speed, and a search position that jumps
//   impossibly far is refused, so nobody can scan the map.
import { randomBytes } from "node:crypto";
import { prisma } from "../prisma/client.js";

export const VISIBILITY = ["public", "followers", "mutuals", "people", "private"] as const;
export const KINDS = ["message", "video"] as const;
/** Hours a spot lasts; null = until its maker deletes it. */
export const DURATIONS = { "3h": 3, "24h": 24, "7d": 24 * 7, "30d": 24 * 30, forever: null } as const;
export type Duration = keyof typeof DURATIONS;

const num = (v: string | undefined, d: number) => (v && Number.isFinite(Number(v)) ? Number(v) : d);
/** Minutes before a shared spot shows up. */
export const SHOW_DELAY_MIN = () => num(process.env.SPOT_SHOW_DELAY_MIN, 30);
export const SEARCH_RADIUS_M = 1500;
export const APPROX_RADIUS_M = 3000;
export const MAX_PER_DAY = 20;
export const MAX_ACTIVE = 100;
export const MAX_FOR_ONE_PERSON = 3;
export const REPORTS_TO_HIDE = 3;
/** How far your real position may be from where you place a spot. */
export const PLACE_ACCURACY_M = 100;
/** Extra room for GPS wobble when opening a spot. */
export const OPEN_SLACK_M = 30;
/** Faster than this between two searches is treated as a "teleport" scan. */
export const MAX_SPEED_KMH = 300;

export const newCode = () => "S" + randomBytes(6).toString("base64url").replace(/[-_]/g, "").toUpperCase().slice(0, 7);

const R = 6_371_000;
const rad = (d: number) => (d * Math.PI) / 180;

/** Metres between two points. */
export function distanceM(aLat: number, aLng: number, bLat: number, bLng: number) {
  const dLat = rad(bLat - aLat);
  const dLng = rad(bLng - aLng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(aLat)) * Math.cos(rad(bLat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** Compass bearing from a to b, 0 = north, clockwise. */
export function bearingDeg(aLat: number, aLng: number, bLat: number, bLng: number) {
  const y = Math.sin(rad(bLng - aLng)) * Math.cos(rad(bLat));
  const x = Math.cos(rad(aLat)) * Math.sin(rad(bLat)) - Math.sin(rad(aLat)) * Math.cos(rad(bLat)) * Math.cos(rad(bLng - aLng));
  return ((Math.atan2(y, x) * 180) / Math.PI + 360) % 360;
}

/** Rounds to a grid of [step] degrees: 0.01 ≈ 1.1 km, 0.0005 ≈ 55 m. */
export const snap = (v: number, step: number) => Math.round(v / step) * step;
export const APPROX_STEP = 0.01;
export const BLUR_STEP = 0.0005;

/** "120 m", "1.2 km": distances are rounded so they can't pinpoint anyone. */
export function roughDistance(m: number) {
  if (m < 100) return "under 100 m";
  if (m < 1000) return `${Math.round(m / 50) * 50} m`;
  return `${(Math.round(m / 100) / 10).toFixed(1)} km`;
}

export function validPoint(lat: unknown, lng: unknown): lat is number {
  return typeof lat === "number" && typeof lng === "number" && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && Number.isFinite(lat) && Number.isFinite(lng);
}

/** A bounding box around a point, for the database pre-filter. */
export function box(lat: number, lng: number, m: number) {
  const dLat = m / 111_320;
  const dLng = m / (111_320 * Math.max(0.01, Math.cos(rad(lat))));
  return { lat: { gte: lat - dLat, lte: lat + dLat }, lng: { gte: lng - dLng, lte: lng + dLng } };
}

/** The no-spot zone this point is in, if any. */
export async function zoneAt(lat: number, lng: number) {
  const near = await prisma.spotZone.findMany({ where: box(lat, lng, 5000) });
  return near.find((z) => distanceM(lat, lng, z.lat, z.lng) <= z.radiusM) ?? null;
}

/** Deletes spots past their end. Run by the AWS API every minute. */
export async function removeExpiredSpots() {
  const r = await prisma.spot.deleteMany({ where: { expiresAt: { lte: new Date() } } });
  return r.count;
}
