import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { r2PublicUrl } from "@/lib/r2";
import {
  CAPSULE_AUDIENCES,
  CAPSULE_INCLUDE,
  CAPSULE_MAX_LEAD_MS,
  CAPSULE_MAX_RECIPIENTS,
  CAPSULE_MIN_LEAD_MS,
  releaseDueCapsules,
  serializeCapsule,
} from "@/lib/capsules";

const createSchema = z.object({
  title: z.string().trim().min(1).max(80),
  note: z.string().trim().max(2000).optional(),
  mediaUrl: z.string().url().optional(),
  mediaType: z.enum(["image", "video"]).optional(),
  audience: z.enum(CAPSULE_AUDIENCES).default("self"),
  unlockAt: z.string().datetime(),
  recipients: z.array(z.string().trim().min(1)).max(CAPSULE_MAX_RECIPIENTS).default([]),
});

// GET /api/capsules?box=mine|received|public
// mine: capsules you made. received: ones made for you (named, or for the
// followers of someone you follow). public: everyone's public capsules.
export const GET = withAuth(async (req, { user }) => {
  // Opens anything due, in case the API's timer hasn't run yet.
  await releaseDueCapsules(20).catch(() => 0);
  const box = new URL(req.url).searchParams.get("box") ?? "mine";
  const blocked = await prisma.blockedUser.findMany({
    where: { OR: [{ blockerId: user.id }, { blockedId: user.id }] },
    select: { blockerId: true, blockedId: true },
  });
  const hidden = blocked.map((b) => (b.blockerId === user.id ? b.blockedId : b.blockerId));

  let where;
  if (box === "mine") {
    where = { ownerId: user.id };
  } else if (box === "received") {
    const following = await prisma.follow.findMany({
      where: { followerId: user.id, status: "accepted" },
      select: { followingId: true },
    });
    where = {
      ownerId: { not: user.id, notIn: hidden },
      OR: [
        { audience: { in: ["people", "followers"] }, recipients: { some: { userId: user.id } } },
        { audience: "followers", ownerId: { in: following.map((f) => f.followingId) } },
      ],
    };
  } else if (box === "public") {
    where = { audience: "public", ownerId: { notIn: hidden } };
  } else {
    return jsonError("Unknown box", 422);
  }

  const capsules = await prisma.timeCapsule.findMany({
    where,
    include: CAPSULE_INCLUDE,
    orderBy: box === "mine" ? { createdAt: "desc" } : { unlockAt: "desc" },
    take: 100,
  });
  const now = new Date();
  return jsonOk({ capsules: capsules.map((c) => serializeCapsule(c, user.id, now)) });
});

// POST /api/capsules — seals a new capsule.
export const POST = withAuth(async (req, { user }) => {
  const parsed = createSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Check the capsule's title, date and people.", 422);
  const data = parsed.data;

  const unlockAt = new Date(data.unlockAt);
  const lead = unlockAt.getTime() - Date.now();
  if (lead < CAPSULE_MIN_LEAD_MS) return jsonError("Pick a time at least 1 hour from now.", 422);
  if (lead > CAPSULE_MAX_LEAD_MS) return jsonError("Pick a date within 25 years.", 422);

  if (!data.note && !data.mediaUrl) return jsonError("Add a note, a photo or a video.", 422);
  if (data.mediaUrl) {
    // Only files this person uploaded for a capsule (POST /api/uploads/direct).
    const prefix = r2PublicUrl(`capsules/${user.id}/`);
    if (!prefix.startsWith("http") || !data.mediaUrl.startsWith(prefix) || !data.mediaType) {
      return jsonError("Upload the photo or video again.", 422);
    }
  }

  const usernames = [...new Set(data.recipients.map((u) => u.replace(/^@/, "").toLowerCase()))];
  if (data.audience === "people" && usernames.length === 0) {
    return jsonError("Choose at least one person.", 422);
  }
  const people = usernames.length
    ? await prisma.user.findMany({
        where: {
          username: { in: usernames, mode: "insensitive" },
          id: { not: user.id },
          // Neither has blocked the other.
          blockedBy: { none: { blockedId: user.id } },
          blocking: { none: { blockerId: user.id } },
        },
        select: { id: true, username: true },
      })
    : [];
  if (data.audience === "people" && people.length === 0) {
    return jsonError("We couldn't find those people.", 422);
  }

  const capsule = await prisma.timeCapsule.create({
    data: {
      ownerId: user.id,
      title: data.title,
      note: data.note || null,
      mediaUrl: data.mediaUrl ?? null,
      mediaType: data.mediaUrl ? data.mediaType! : null,
      audience: data.audience,
      unlockAt,
      recipients: { create: people.map((p) => ({ userId: p.id })) },
    },
    include: CAPSULE_INCLUDE,
  });
  return jsonOk({ capsule: serializeCapsule(capsule, user.id) }, 201);
});
