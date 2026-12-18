import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import {
  CAPSULE_AUDIENCES,
  CAPSULE_INCLUDE,
  CAPSULE_MAX_ITEMS,
  CAPSULE_MAX_PEOPLE,
  CAPSULE_OCCASIONS,
  releaseDueCapsules,
  serializeCapsule,
} from "@/lib/capsules";
import { checkUnlockAt, itemSchema, notifyInvited, personSchema, resolvePeople, sealItem } from "@/lib/capsule-routes";

const createSchema = z.object({
  title: z.string().trim().min(1).max(80),
  occasion: z.enum(CAPSULE_OCCASIONS).nullish(),
  audience: z.enum(CAPSULE_AUDIENCES).default("self"),
  unlockAt: z.string().datetime({ offset: true }),
  items: z.array(itemSchema).min(1).max(CAPSULE_MAX_ITEMS),
  people: z.array(personSchema).max(CAPSULE_MAX_PEOPLE).default([]),
});

// GET /api/capsules?box=mine|shared|received|public[&user=username]
// mine: capsules you made. shared: ones you were invited to add to.
// received: ones made for you (named, or for the followers of someone you
// follow). public: everyone's public capsules, or one person's with ?user=.
export const GET = withAuth(async (req, { user }) => {
  // Opens anything due, in case the API's timer hasn't run yet.
  await releaseDueCapsules(20).catch(() => 0);
  const params = new URL(req.url).searchParams;
  const box = params.get("box") ?? "mine";
  const blocked = await prisma.blockedUser.findMany({
    where: { OR: [{ blockerId: user.id }, { blockedId: user.id }] },
    select: { blockerId: true, blockedId: true },
  });
  const hidden = blocked.map((b) => (b.blockerId === user.id ? b.blockedId : b.blockerId));

  let where;
  if (box === "mine") {
    where = { ownerId: user.id };
  } else if (box === "shared") {
    where = { ownerId: { notIn: hidden }, members: { some: { userId: user.id, role: "contributor" } } };
  } else if (box === "received") {
    const following = await prisma.follow.findMany({
      where: { followerId: user.id, status: "accepted" },
      select: { followingId: true },
    });
    where = {
      ownerId: { not: user.id, notIn: hidden },
      OR: [
        { audience: { in: ["people", "followers"] }, members: { some: { userId: user.id, role: "recipient" } } },
        { audience: "followers", ownerId: { in: following.map((f) => f.followingId) } },
      ],
    };
  } else if (box === "public") {
    const username = params.get("user")?.replace(/^@/, "").toLowerCase();
    let ownerFilter: { notIn: string[] } | string = { notIn: hidden };
    if (username) {
      const owner = await prisma.user.findUnique({ where: { username }, select: { id: true } });
      if (!owner || hidden.includes(owner.id)) return jsonOk({ capsules: [] });
      ownerFilter = owner.id;
    }
    where = { audience: "public", ownerId: ownerFilter };
  } else {
    return jsonError("Unknown box", 422);
  }

  const capsules = await prisma.timeCapsule.findMany({
    where,
    include: CAPSULE_INCLUDE,
    orderBy: box === "mine" || box === "shared" ? { createdAt: "desc" } : { unlockAt: "desc" },
    take: 100,
  });
  const now = new Date();
  return jsonOk({ capsules: capsules.map((c) => serializeCapsule(c, user.id, now)) });
});

// POST /api/capsules — seals a new capsule and tells the invited people.
export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, `capsule-create:${user.id}`, 30, 60 * 60_000))) {
    return jsonError("That's a lot of capsules. Try again in a while.", 429);
  }
  const parsed = createSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Check the capsule's title, date, contents and people.", 422);
  const data = parsed.data;

  const unlockAt = checkUnlockAt(data.unlockAt);
  if (typeof unlockAt === "string") return jsonError(unlockAt, 422);

  const items = [];
  for (const item of data.items) {
    const sealed = sealItem(user.id, item);
    if (typeof sealed === "string") return jsonError(sealed, 422);
    items.push({ ...sealed, addedById: user.id });
  }

  const people = await resolvePeople(user.id, data.people);
  if (data.people.length > 0 && people.length === 0) return jsonError("We couldn't find those people.", 422);
  // Everyone invited gets it when it opens, helpers included.
  if (data.audience === "people" && people.length === 0) {
    return jsonError("Choose at least one person to send it to.", 422);
  }

  const capsule = await prisma.timeCapsule.create({
    data: {
      ownerId: user.id,
      title: data.title,
      occasion: data.occasion ?? null,
      audience: data.audience,
      unlockAt,
      items: { create: items.map(({ kind, bodyEnc }) => ({ kind, bodyEnc, addedById: user.id })) },
      members: { create: people.map((p) => ({ userId: p.userId, role: p.role })) },
    },
    include: CAPSULE_INCLUDE,
  });
  await notifyInvited(capsule, people).catch(() => {});
  return jsonOk({ capsule: serializeCapsule(capsule, user.id) }, 201);
});
