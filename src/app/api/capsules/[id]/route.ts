import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import {
  CAPSULE_AUDIENCES,
  CAPSULE_INCLUDE,
  CAPSULE_MAX_PEOPLE,
  CAPSULE_OCCASIONS,
  CAPSULE_ROLES,
  canSeeCapsule,
  isCapsuleOpen,
  serializeCapsule,
} from "@/lib/capsules";
import {
  checkUnlockAt,
  deleteItemFiles,
  notifyCancelled,
  notifyInvited,
  personSchema,
  resolvePeople,
} from "@/lib/capsule-routes";

const load = (id: string) => prisma.timeCapsule.findUnique({ where: { id }, include: CAPSULE_INCLUDE });

// GET /api/capsules/:id — the capsule; its contents only once it's open.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const capsule = await load(params.id);
  if (!capsule || !(await canSeeCapsule(capsule, user.id))) return jsonError("Capsule not found", 404);
  if (isCapsuleOpen(capsule) && capsule.ownerId !== user.id) {
    await prisma.capsuleMember
      .updateMany({ where: { capsuleId: capsule.id, userId: user.id, openedAt: null }, data: { openedAt: new Date() } })
      .catch(() => {});
  }
  return jsonOk({ capsule: serializeCapsule(capsule, user.id) });
});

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

// PATCH /api/capsules/:id — the owner changes a sealed capsule: its title,
// occasion, date, who it's for, and who may add to it.
export const PATCH = withAuth<{ id: string }>(async (req, { user, params }) => {
  const capsule = await load(params.id);
  if (!capsule || capsule.ownerId !== user.id) return jsonError("Capsule not found", 404);
  if (isCapsuleOpen(capsule)) return jsonError("This capsule has already opened.", 409);
  const parsed = patchSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Check the changes.", 422);
  const d = parsed.data;

  let unlockAt: Date | undefined;
  if (d.unlockAt) {
    const checked = checkUnlockAt(d.unlockAt);
    if (typeof checked === "string") return jsonError(checked, 422);
    unlockAt = checked;
  }

  const lower = (u: string) => u.replace(/^@/, "").toLowerCase();
  const byName = new Map(capsule.members.map((m) => [m.user.username.toLowerCase(), m]));
  const removeIds = (d.removePeople ?? []).map((u) => byName.get(lower(u))?.userId).filter((x): x is string => Boolean(x));
  const added = (await resolvePeople(user.id, d.addPeople ?? [])).filter((p) => !byName.has(p.username.toLowerCase()));
  const roleChanges = (d.setRoles ?? [])
    .map((r) => ({ member: byName.get(lower(r.username)), role: r.role }))
    .filter((r) => r.member && r.member.role !== r.role && !removeIds.includes(r.member.userId));

  const remaining = capsule.members.length - removeIds.length + added.length;
  if (remaining > CAPSULE_MAX_PEOPLE) return jsonError(`A capsule can have up to ${CAPSULE_MAX_PEOPLE} people.`, 422);
  const audience = d.audience ?? capsule.audience;
  if (audience === "people") {
    const recipients =
      capsule.members.filter(
        (m) =>
          !removeIds.includes(m.userId) &&
          (roleChanges.find((r) => r.member!.userId === m.userId)?.role ?? m.role) === "recipient",
      ).length + added.filter((p) => p.role === "recipient").length;
    if (recipients === 0) return jsonError("Choose at least one person to receive it.", 422);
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
  await notifyInvited(capsule, [...added, ...roleChanges.filter((r) => r.role === "contributor").map((r) => ({ userId: r.member!.userId, role: r.role }))]).catch(() => {});

  const updated = await load(capsule.id);
  return jsonOk({ capsule: serializeCapsule(updated!, user.id) });
});

// DELETE /api/capsules/:id — the owner cancels a sealed capsule (its people
// are told it won't open), or deletes an opened one for everyone.
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const capsule = await load(params.id);
  if (!capsule || capsule.ownerId !== user.id) return jsonError("Capsule not found", 404);
  const sealed = !isCapsuleOpen(capsule) && !capsule.unlockedAt;
  await prisma.timeCapsule.delete({ where: { id: capsule.id } });
  await deleteItemFiles(capsule.items).catch(() => {});
  if (sealed) {
    await notifyCancelled(capsule, capsule.members.map((m) => m.userId), user.id).catch(() => {});
  }
  return jsonOk({ ok: true, cancelled: sealed });
});
