import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import {
  CAPSULE_AUDIENCES,
  CAPSULE_INCLUDE,
  CAPSULE_MAX_ITEMS,
  CAPSULE_MAX_PEOPLE,
  CAPSULE_OCCASIONS,
  CAPSULE_ROLES,
  canSeeCapsule,
  capsuleRole,
  isCapsuleOpen,
  releaseDueCapsules,
  serializeCapsule,
} from "./capsules.js";
import {
  checkUnlockAt,
  deleteItemFiles,
  itemSchema,
  notifyCancelled,
  notifyInvited,
  personSchema,
  resolvePeople,
  sealItem,
} from "./capsule-routes.js";

// FLIQ FUTURE request handlers, shared by the website's /api/capsules routes
// and the AWS API's capsules controller. Rate limits stay with each server.

const load = (id: string) => prisma.timeCapsule.findUnique({ where: { id }, include: CAPSULE_INCLUDE });

const createSchema = z.object({
  title: z.string().trim().min(1).max(80),
  occasion: z.enum(CAPSULE_OCCASIONS).nullish(),
  audience: z.enum(CAPSULE_AUDIENCES).default("self"),
  unlockAt: z.string().datetime({ offset: true }),
  items: z.array(itemSchema).min(1).max(CAPSULE_MAX_ITEMS),
  people: z.array(personSchema).max(CAPSULE_MAX_PEOPLE).default([]),
});

/**
 * GET /api/capsules?box=mine|shared|received|public[&user=username]
 * mine: capsules you made. shared: ones you were invited to add to.
 * received: ones made for you (named, or for the followers of someone you
 * follow). public: everyone's public capsules, or one person's with ?user=.
 */
export async function listCapsules(userId: string, box: string, username: string | null): Promise<Reply> {
  // Opens anything due, in case the timer hasn't run yet.
  await releaseDueCapsules(20).catch(() => 0);
  const blocked = await prisma.blockedUser.findMany({
    where: { OR: [{ blockerId: userId }, { blockedId: userId }] },
    select: { blockerId: true, blockedId: true },
  });
  const hidden = blocked.map((b) => (b.blockerId === userId ? b.blockedId : b.blockerId));

  let where;
  if (box === "mine") {
    where = { ownerId: userId };
  } else if (box === "shared") {
    where = { ownerId: { notIn: hidden }, members: { some: { userId, role: "contributor" } } };
  } else if (box === "received") {
    const following = await prisma.follow.findMany({
      where: { followerId: userId, status: "accepted" },
      select: { followingId: true },
    });
    where = {
      ownerId: { not: userId, notIn: hidden },
      OR: [
        { audience: { in: ["people", "followers"] }, members: { some: { userId, role: "recipient" } } },
        { audience: "followers", ownerId: { in: following.map((f) => f.followingId) } },
      ],
    };
  } else if (box === "public") {
    const name = username?.replace(/^@/, "").toLowerCase();
    let ownerFilter: { notIn: string[] } | string = { notIn: hidden };
    if (name) {
      const owner = await prisma.user.findUnique({ where: { username: name }, select: { id: true } });
      if (!owner || hidden.includes(owner.id)) return ok({ capsules: [] });
      ownerFilter = owner.id;
    }
    where = { audience: "public", ownerId: ownerFilter };
  } else {
    return fail("Unknown box", 422);
  }

  const capsules = await prisma.timeCapsule.findMany({
    where,
    include: CAPSULE_INCLUDE,
    orderBy: box === "mine" || box === "shared" ? { createdAt: "desc" } : { unlockAt: "desc" },
    take: 100,
  });
  const now = new Date();
  return ok({ capsules: capsules.map((c) => serializeCapsule(c, userId, now)) });
}

/** POST /api/capsules — seals a new capsule and tells the invited people. */
export async function createCapsule(userId: string, input: unknown): Promise<Reply> {
  const parsed = createSchema.safeParse(input);
  if (!parsed.success) return fail("Check the capsule's title, date, contents and people.", 422);
  const data = parsed.data;

  const unlockAt = checkUnlockAt(data.unlockAt);
  if (typeof unlockAt === "string") return fail(unlockAt, 422);

  const items = [];
  for (const item of data.items) {
    const sealed = sealItem(userId, item);
    if (typeof sealed === "string") return fail(sealed, 422);
    items.push(sealed);
  }

  const people = await resolvePeople(userId, data.people);
  if (data.people.length > 0 && people.length === 0) return fail("We couldn't find those people.", 422);
  // Everyone invited gets it when it opens, helpers included.
  if (data.audience === "people" && people.length === 0) {
    return fail("Choose at least one person to send it to.", 422);
  }

  const capsule = await prisma.timeCapsule.create({
    data: {
      ownerId: userId,
      title: data.title,
      occasion: data.occasion ?? null,
      audience: data.audience,
      unlockAt,
      items: { create: items.map(({ kind, bodyEnc }) => ({ kind, bodyEnc, addedById: userId })) },
      members: { create: people.map((p) => ({ userId: p.userId, role: p.role })) },
    },
    include: CAPSULE_INCLUDE,
  });
  await notifyInvited(capsule, people).catch(() => {});
  return ok({ capsule: serializeCapsule(capsule, userId) }, 201);
}

/** GET /api/capsules/:id — the capsule; its contents only once it's open. */
export async function getCapsule(userId: string, id: string): Promise<Reply> {
  const capsule = await load(id);
  if (!capsule || !(await canSeeCapsule(capsule, userId))) return fail("Capsule not found", 404);
  if (isCapsuleOpen(capsule) && capsule.ownerId !== userId) {
    await prisma.capsuleMember
      .updateMany({ where: { capsuleId: capsule.id, userId, openedAt: null }, data: { openedAt: new Date() } })
      .catch(() => {});
  }
  return ok({ capsule: serializeCapsule(capsule, userId) });
}

const patchSchema = z.object({
  title: z.string().trim().min(1).max(80).optional(),
  occasion: z.enum(CAPSULE_OCCASIONS).nullish(),
  audience: z.enum(CAPSULE_AUDIENCES).optional(),
  unlockAt: z.string().datetime({ offset: true }).optional(),
  addPeople: z.array(personSchema).max(CAPSULE_MAX_PEOPLE).optional(),
  removePeople: z.array(z.string().trim().min(1)).max(CAPSULE_MAX_PEOPLE).optional(),
  setRoles: z
    .array(z.object({ username: z.string().trim().min(1), role: z.enum(CAPSULE_ROLES) }))
    .max(CAPSULE_MAX_PEOPLE)
    .optional(),
});

/**
 * PATCH /api/capsules/:id — the owner changes a sealed capsule: its title,
 * occasion, date, who it's for, and who may add to it.
 */
export async function updateCapsule(userId: string, id: string, input: unknown): Promise<Reply> {
  const capsule = await load(id);
  if (!capsule || capsule.ownerId !== userId) return fail("Capsule not found", 404);
  if (isCapsuleOpen(capsule)) return fail("This capsule has already opened.", 409);
  const parsed = patchSchema.safeParse(input);
  if (!parsed.success) return fail("Check the changes.", 422);
  const d = parsed.data;

  let unlockAt: Date | undefined;
  if (d.unlockAt) {
    const checked = checkUnlockAt(d.unlockAt);
    if (typeof checked === "string") return fail(checked, 422);
    unlockAt = checked;
  }

  const lower = (u: string) => u.replace(/^@/, "").toLowerCase();
  const byName = new Map(capsule.members.map((m) => [m.user.username.toLowerCase(), m]));
  const removeIds = (d.removePeople ?? []).map((u) => byName.get(lower(u))?.userId).filter((x): x is string => Boolean(x));
  const added = (await resolvePeople(userId, d.addPeople ?? [])).filter((p) => !byName.has(p.username.toLowerCase()));
  const roleChanges = (d.setRoles ?? [])
    .map((r) => ({ member: byName.get(lower(r.username)), role: r.role }))
    .filter((r) => r.member && r.member.role !== r.role && !removeIds.includes(r.member.userId));

  const remaining = capsule.members.length - removeIds.length + added.length;
  if (remaining > CAPSULE_MAX_PEOPLE) return fail(`A capsule can have up to ${CAPSULE_MAX_PEOPLE} people.`, 422);
  const audience = d.audience ?? capsule.audience;
  if (audience === "people") {
    // Everyone invited gets it when it opens, helpers included.
    const people = capsule.members.filter((m) => !removeIds.includes(m.userId)).length + added.length;
    if (people === 0) return fail("Choose at least one person to send it to.", 422);
  }

  await prisma.$transaction([
    prisma.timeCapsule.update({
      where: { id: capsule.id },
      data: {
        ...(d.title ? { title: d.title } : {}),
        ...(d.occasion !== undefined ? { occasion: d.occasion } : {}),
        ...(d.audience ? { audience: d.audience } : {}),
        ...(unlockAt ? { unlockAt } : {}),
      },
    }),
    prisma.capsuleMember.deleteMany({ where: { capsuleId: capsule.id, userId: { in: removeIds } } }),
    // Someone who is no longer a contributor takes back what they added.
    prisma.capsuleItem.deleteMany({ where: { capsuleId: capsule.id, addedById: { in: removeIds } } }),
    ...roleChanges.map((r) =>
      prisma.capsuleMember.update({
        where: { capsuleId_userId: { capsuleId: capsule.id, userId: r.member!.userId } },
        data: { role: r.role },
      }),
    ),
    prisma.capsuleMember.createMany({ data: added.map((p) => ({ capsuleId: capsule.id, userId: p.userId, role: p.role })) }),
  ]);
  const removedItems = capsule.items.filter((i) => removeIds.includes(i.addedById));
  await deleteItemFiles(removedItems).catch(() => {});
  await notifyInvited(capsule, [
    ...added,
    ...roleChanges.filter((r) => r.role === "contributor").map((r) => ({ userId: r.member!.userId, role: r.role })),
  ]).catch(() => {});

  const updated = await load(capsule.id);
  return ok({ capsule: serializeCapsule(updated!, userId) });
}

/**
 * DELETE /api/capsules/:id — the owner cancels a sealed capsule (its people
 * are told it won't open), or deletes an opened one for everyone.
 */
export async function deleteCapsule(userId: string, id: string): Promise<Reply> {
  const capsule = await load(id);
  if (!capsule || capsule.ownerId !== userId) return fail("Capsule not found", 404);
  const sealed = !isCapsuleOpen(capsule) && !capsule.unlockedAt;
  await prisma.timeCapsule.delete({ where: { id: capsule.id } });
  await deleteItemFiles(capsule.items).catch(() => {});
  if (sealed) {
    await notifyCancelled(capsule, capsule.members.map((m) => m.userId), userId).catch(() => {});
  }
  return ok({ ok: true, cancelled: sealed });
}

/**
 * POST /api/capsules/:id/items — the owner or a contributor adds a note,
 * photo, video or audio clip to a sealed capsule.
 */
export async function addCapsuleItem(userId: string, id: string, input: unknown): Promise<Reply> {
  const capsule = await load(id);
  const role = capsule ? capsuleRole(capsule, userId) : null;
  if (!capsule || (role !== "owner" && role !== "contributor")) return fail("Capsule not found", 404);
  if (isCapsuleOpen(capsule)) return fail("This capsule has already opened.", 409);
  if (capsule.items.length >= CAPSULE_MAX_ITEMS) return fail(`A capsule can hold up to ${CAPSULE_MAX_ITEMS} things.`, 422);
  const parsed = itemSchema.safeParse(input);
  if (!parsed.success) return fail("Add a note, photo, video or audio clip.", 422);
  const sealed = sealItem(userId, parsed.data);
  if (typeof sealed === "string") return fail(sealed, 422);
  await prisma.capsuleItem.create({ data: { capsuleId: capsule.id, addedById: userId, ...sealed } });
  const updated = await load(capsule.id);
  return ok({ capsule: serializeCapsule(updated!, userId) }, 201);
}

/**
 * DELETE /api/capsules/:id/items/:itemId — takes something back out of a
 * sealed capsule: your own, or anything if it's your capsule.
 */
export async function removeCapsuleItem(userId: string, id: string, itemId: string): Promise<Reply> {
  const item = await prisma.capsuleItem.findUnique({
    where: { id: itemId },
    select: { id: true, kind: true, bodyEnc: true, addedById: true, capsule: { select: { id: true, ownerId: true, unlockAt: true } } },
  });
  if (!item || item.capsule.id !== id) return fail("Not found", 404);
  if (item.addedById !== userId && item.capsule.ownerId !== userId) return fail("Not found", 404);
  if (isCapsuleOpen(item.capsule)) return fail("This capsule has already opened.", 409);
  const count = await prisma.capsuleItem.count({ where: { capsuleId: item.capsule.id } });
  if (count <= 1) return fail("A capsule needs at least one thing inside. Cancel the capsule instead.", 409);
  await prisma.capsuleItem.delete({ where: { id: item.id } });
  await deleteItemFiles([item]).catch(() => {});
  const updated = await load(item.capsule.id);
  return ok({ capsule: serializeCapsule(updated!, userId) });
}

/**
 * POST /api/capsules/:id/leave — an invited person takes themselves off a
 * capsule. A contributor's additions leave with them while it's sealed.
 */
export async function leaveCapsule(userId: string, id: string): Promise<Reply> {
  const member = await prisma.capsuleMember.findUnique({
    where: { capsuleId_userId: { capsuleId: id, userId } },
    select: { capsule: { select: { unlockAt: true } } },
  });
  if (!member) return fail("Capsule not found", 404);
  const sealed = member.capsule.unlockAt.getTime() > Date.now();
  if (sealed) {
    const mine = await prisma.capsuleItem.findMany({
      where: { capsuleId: id, addedById: userId },
      select: { kind: true, bodyEnc: true },
    });
    const total = await prisma.capsuleItem.count({ where: { capsuleId: id } });
    if (mine.length > 0 && mine.length < total) {
      await prisma.capsuleItem.deleteMany({ where: { capsuleId: id, addedById: userId } });
      await deleteItemFiles(mine).catch(() => {});
    }
  }
  await prisma.capsuleMember.delete({ where: { capsuleId_userId: { capsuleId: id, userId } } });
  return ok({ ok: true });
}
