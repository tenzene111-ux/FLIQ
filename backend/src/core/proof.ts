import { createHmac, hkdfSync, randomBytes, timingSafeEqual } from "node:crypto";
import { prisma } from "../prisma/client.js";

// FLIQ PROOF rules, shared by the website and the AWS API (copied to
// backend/src/core). A credential is one fact, never a score:
//   skill        a skill at least VOUCHES_NEEDED people you really worked with
//                (same CO-CREATE project, or an accepted DNA credit) vouched for
//   project      a finished project: a published CO-CREATE video you were in,
//                or a video that credits you (accepted)
//   achievement  given by FLIQ from real activity (ACHIEVEMENTS below), or by
//                the FLIQ team
// Each active credential is signed with a server key so its public check
// page can tell a real one from an edited one.

export const KINDS = ["skill", "project", "achievement"] as const;
export const VISIBILITY = ["private", "followers", "public"] as const;
export type Visibility = (typeof VISIBILITY)[number];

export const VOUCHES_NEEDED = 2;
export const MAX_ASKS = 5;
export const MAX_SKILLS = 30;
export const MAX_PENDING_SKILLS = 5;
export const SKILL_YEARS = 3;
/** Accounts younger than this can't vouch (stops throwaway accounts). */
export const MIN_VOUCHER_AGE_DAYS = 7;
/** More vouches than this from one person in a day is refused. */
export const VOUCH_BURST = 10;
/** A vouch back within this many days for someone who vouched for you is flagged. */
export const RECIPROCAL_DAYS = 30;
/** Open reports from this many different people put a credential on hold. */
export const REPORTS_TO_HOLD = 3;

export const ROLE_LABEL: Record<string, string> = {
  co_creator: "Co-creator",
  editor: "Editor",
  camera: "Camera",
  music: "Music",
  writer: "Writer",
  featured: "Featured",
  other: "Contributor",
};

const DAY = 24 * 60 * 60 * 1000;

// ---- Signing ----------------------------------------------------------------

function signingKey(): Buffer {
  const explicit = process.env.PROOF_SIGNING_KEY;
  if (explicit) return Buffer.from(hkdfSync("sha256", explicit, "fliq-proof", "credential-v1", 32));
  const secret = process.env.JWT_SECRET || "dev-secret-change-in-production";
  return Buffer.from(hkdfSync("sha256", secret, "fliq-proof", "credential-v1", 32));
}

/** The same JSON whatever order the keys were written in. */
export function stable(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(stable).join(",")}]`;
  if (value && typeof value === "object") {
    const o = value as Record<string, unknown>;
    return `{${Object.keys(o)
      .sort()
      .filter((k) => o[k] !== undefined)
      .map((k) => `${JSON.stringify(k)}:${stable(o[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(value ?? null);
}

export type Signable = {
  id: string;
  holderId: string;
  kind: string;
  title: string;
  detail: string | null;
  claims: unknown;
  issuer: string;
  code: string;
  issuedAt: Date | null;
  expiresAt: Date | null;
};

function payload(c: Signable): string {
  return stable({
    v: 1,
    id: c.id,
    holder: c.holderId,
    kind: c.kind,
    title: c.title,
    detail: c.detail ?? null,
    claims: c.claims ?? {},
    issuer: c.issuer,
    code: c.code,
    issuedAt: c.issuedAt ? c.issuedAt.toISOString() : null,
    expiresAt: c.expiresAt ? c.expiresAt.toISOString() : null,
  });
}

export function signCredential(c: Signable): string {
  return createHmac("sha256", signingKey()).update(payload(c)).digest("base64url");
}

export function signatureOk(c: Signable & { signature: string | null }): boolean {
  if (!c.signature) return false;
  const want = Buffer.from(signCredential(c));
  const got = Buffer.from(c.signature);
  return want.length === got.length && timingSafeEqual(want, got);
}

/** 12 letters and digits, easy to read aloud (no 0/O, 1/I). */
export function newCode(): string {
  const abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = randomBytes(12);
  return Array.from(bytes, (b) => abc[b % abc.length]).join("");
}

export function newShareToken(): string {
  return randomBytes(18).toString("base64url");
}

// ---- Status -----------------------------------------------------------------

export type Shown = "active" | "pending" | "flagged" | "revoked" | "expired" | "tampered";

export function statusOf(c: Signable & { status: string; signature: string | null }, now = new Date()): Shown {
  if (c.status === "revoked") return "revoked";
  if (c.status === "flagged") return "flagged";
  if (c.status === "pending") return "pending";
  if (c.expiresAt && c.expiresAt <= now) return "expired";
  if (!signatureOk(c)) return "tampered";
  return "active";
}

export const STATUS_TEXT: Record<Shown, string> = {
  active: "Verified",
  pending: "Waiting for vouches",
  flagged: "On hold while the FLIQ team checks it",
  revoked: "Revoked",
  expired: "Expired",
  tampered: "Doesn't match FLIQ's records",
};

// ---- Working together --------------------------------------------------------

export type Relation = "cocreate" | "credit";

/** How two people really worked together, or null if they never did. */
export async function workedTogether(a: string, b: string): Promise<Relation | null> {
  if (a === b) return null;
  const shared = await prisma.coProjectMember.findFirst({
    where: {
      userId: a,
      status: "active",
      project: { members: { some: { userId: b, status: "active" } } },
    },
    select: { id: true },
  });
  if (shared) return "cocreate";
  const credit = await prisma.videoContributor.findFirst({
    where: {
      status: "accepted",
      OR: [
        { userId: a, video: { userId: b } },
        { userId: b, video: { userId: a } },
      ],
    },
    select: { id: true },
  });
  return credit ? "credit" : null;
}

export async function blockedEitherWay(a: string, b: string): Promise<boolean> {
  const n = await prisma.blockedUser.count({
    where: {
      OR: [
        { blockerId: a, blockedId: b },
        { blockerId: b, blockedId: a },
      ],
    },
  });
  return n > 0;
}

/** People someone worked with, newest first, with what they made together. */
export async function collaboratorsOf(userId: string) {
  const people = new Map<string, { userId: string; relations: Set<Relation>; projects: number; credits: number; last: Date }>();
  const add = (id: string, relation: Relation, at: Date) => {
    if (id === userId) return;
    const p = people.get(id) ?? { userId: id, relations: new Set<Relation>(), projects: 0, credits: 0, last: at };
    p.relations.add(relation);
    if (relation === "cocreate") p.projects += 1;
    else p.credits += 1;
    if (at > p.last) p.last = at;
    people.set(id, p);
  };
  const mine = await prisma.coProjectMember.findMany({
    where: { userId, status: "active" },
    select: {
      project: {
        select: {
          updatedAt: true,
          members: { where: { status: "active" }, select: { userId: true } },
        },
      },
    },
    take: 300,
  });
  for (const m of mine) for (const o of m.project.members) add(o.userId, "cocreate", m.project.updatedAt);
  const credits = await prisma.videoContributor.findMany({
    where: { status: "accepted", OR: [{ userId }, { video: { userId } }] },
    select: { userId: true, respondedAt: true, createdAt: true, video: { select: { userId: true } } },
    take: 300,
  });
  for (const c of credits) {
    const other = c.userId === userId ? c.video.userId : c.userId;
    add(other, "credit", c.respondedAt ?? c.createdAt);
  }
  return [...people.values()].sort((x, y) => y.last.getTime() - x.last.getTime());
}

// ---- Credentials FLIQ gives from real activity -----------------------------------

export type Achievement = { key: string; title: string; detail: string; claims: Record<string, unknown> };

/** Achievements FLIQ authorizes, each from a fact in the database. */
export async function earnedAchievements(userId: string): Promise<Achievement[]> {
  const [videos, lives, followers, stories, collabs, capsules] = await Promise.all([
    prisma.video.count({ where: { userId, status: "published" } }),
    prisma.liveStream.count({ where: { userId, status: { in: ["live", "ended"] } } }),
    prisma.follow.count({ where: { followingId: userId, status: "accepted" } }),
    prisma.choiceEdge.count({ where: { root: { userId, status: "published" } } }),
    prisma.coProjectMember.count({ where: { userId, status: "active", project: { status: "published" } } }),
    prisma.timeCapsule.count({ where: { ownerId: userId, unlockedAt: { not: null } } }),
  ]);
  const out: Achievement[] = [];
  if (videos >= 1) out.push({ key: "first_video", title: "First video", detail: "Posted a first video on FLIQ", claims: { rule: "first_video" } });
  if (videos >= 50) out.push({ key: "videos_50", title: "50 videos", detail: "Posted 50 videos on FLIQ", claims: { rule: "videos_50" } });
  if (lives >= 1) out.push({ key: "first_live", title: "First LIVE", detail: "Went LIVE on FLIQ", claims: { rule: "first_live" } });
  if (followers >= 100) out.push({ key: "followers_100", title: "100 followers", detail: "Reached 100 followers", claims: { rule: "followers_100" } });
  if (followers >= 1000) out.push({ key: "followers_1000", title: "1,000 followers", detail: "Reached 1,000 followers", claims: { rule: "followers_1000" } });
  if (stories >= 1) out.push({ key: "story_maker", title: "Story maker", detail: "Published an interactive story", claims: { rule: "story_maker" } });
  if (collabs >= 1) out.push({ key: "first_collab", title: "Team player", detail: "Finished a CO-CREATE project with others", claims: { rule: "first_collab" } });
  if (capsules >= 1) out.push({ key: "time_traveller", title: "Time traveller", detail: "A time capsule you sealed has opened", claims: { rule: "time_traveller" } });
  return out;
}

type Fact = { sourceKey: string; kind: "project" | "achievement"; title: string; detail: string; claims: Record<string, unknown> };

const short = (s: string, n = 60) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

/** Finished projects: published CO-CREATE videos and accepted credits. */
async function projectFacts(userId: string): Promise<Fact[]> {
  const facts: Fact[] = [];
  const projects = await prisma.coProjectMember.findMany({
    where: { userId, status: "active", project: { status: "published", videoId: { not: null } } },
    select: {
      creditRole: true,
      project: {
        select: {
          id: true,
          title: true,
          videoId: true,
          members: { where: { status: "active" }, select: { user: { select: { username: true } } } },
        },
      },
    },
    take: 200,
  });
  const ids = projects.map((m) => m.project.videoId).filter((v): v is string => !!v);
  const published = new Set(
    (await prisma.video.findMany({ where: { id: { in: ids }, status: "published" }, select: { id: true } })).map((v) => v.id),
  );
  for (const m of projects) {
    const p = m.project;
    if (!p.videoId || !published.has(p.videoId)) continue;
    const people = p.members.length;
    facts.push({
      sourceKey: `cocreate:${p.id}`,
      kind: "project",
      title: `${ROLE_LABEL[m.creditRole] ?? "Contributor"} on "${short(p.title)}"`,
      detail: `Made with ${people} ${people === 1 ? "person" : "people"} in FLIQ CO-CREATE`,
      claims: { source: "cocreate", projectId: p.id, videoId: p.videoId, role: m.creditRole, people },
    });
  }
  const credits = await prisma.videoContributor.findMany({
    where: { userId, status: "accepted", video: { status: "published" } },
    select: {
      id: true,
      role: true,
      videoId: true,
      video: { select: { caption: true, user: { select: { username: true } } } },
    },
    take: 200,
  });
  const seen = new Set(facts.map((f) => f.claims.videoId));
  for (const c of credits) {
    if (seen.has(c.videoId)) continue;
    facts.push({
      sourceKey: `credit:${c.videoId}`,
      kind: "project",
      title: `${ROLE_LABEL[c.role] ?? "Contributor"} on @${c.video.user.username}'s video`,
      detail: c.video.caption ? short(c.video.caption, 120) : "Credited on FLIQ",
      claims: { source: "credit", videoId: c.videoId, role: c.role, creator: c.video.user.username },
    });
  }
  return facts;
}

/**
 * Brings someone's FLIQ-given credentials up to date: issues new ones for new
 * facts and revokes ones whose fact is gone (video taken down, credit removed).
 * Team-given achievements and skills are left alone.
 */
export async function syncSystemCredentials(userId: string): Promise<void> {
  const facts: Fact[] = [
    ...(await projectFacts(userId)),
    ...(await earnedAchievements(userId)).map((a) => ({
      sourceKey: `achievement:${a.key}`,
      kind: "achievement" as const,
      title: a.title,
      detail: a.detail,
      claims: a.claims,
    })),
  ];
  const existing = await prisma.credential.findMany({
    where: { holderId: userId, issuer: "system" },
    select: { id: true, sourceKey: true, status: true },
  });
  const byKey = new Map(existing.map((c) => [c.sourceKey, c]));
  const now = new Date();
  for (const f of facts) {
    const had = byKey.get(f.sourceKey);
    if (had) continue; // revoked ones stay revoked; an achievement isn't re-given
    const code = newCode();
    const created = await prisma.credential
      .create({
        data: {
          holderId: userId,
          kind: f.kind,
          title: f.title,
          detail: f.detail,
          claims: f.claims as object,
          issuer: "system",
          status: "active",
          visibility: "private",
          code,
          sourceKey: f.sourceKey,
          issuedAt: now,
        },
      })
      .catch(() => null); // two syncs at once: the other one made it
    if (created) {
      await prisma.credential.update({ where: { id: created.id }, data: { signature: signCredential(created) } });
    }
  }
  // Projects whose video or credit is gone lose their credential.
  const live = new Set(facts.map((f) => f.sourceKey));
  const gone = existing.filter((c) => c.sourceKey?.match(/^(cocreate|credit):/) && !live.has(c.sourceKey) && c.status !== "revoked");
  if (gone.length) {
    await prisma.credential.updateMany({
      where: { id: { in: gone.map((g) => g.id) } },
      data: { status: "revoked", revokedAt: now, revokedReason: "The video or credit behind it is no longer on FLIQ" },
    });
  }
}

/** Turns a skill on once enough vouches are in. */
export async function activateIfReady(credentialId: string): Promise<boolean> {
  const c = await prisma.credential.findUnique({ where: { id: credentialId }, include: { _count: { select: { vouches: true } } } });
  if (!c || c.kind !== "skill" || c.status !== "pending" || c._count.vouches < VOUCHES_NEEDED) return false;
  const now = new Date();
  const expiresAt = new Date(now.getTime() + SKILL_YEARS * 365 * DAY);
  const signed = signCredential({ ...c, issuedAt: now, expiresAt });
  const done = await prisma.credential.updateMany({
    where: { id: c.id, status: "pending" },
    data: { status: "active", issuedAt: now, expiresAt, signature: signed },
  });
  return done.count > 0;
}

export async function notifyProof(recipientId: string, actorId: string | null, text: string) {
  if (actorId && recipientId === actorId) return;
  await prisma.notification
    .create({ data: { recipientId, actorId, type: "proof", commentText: text.slice(0, 300) } })
    .catch(() => undefined);
}

export const ageDays = (d: Date, now = new Date()) => (now.getTime() - d.getTime()) / DAY;
export { DAY };
