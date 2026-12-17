import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { CAPSULE_INCLUDE, CAPSULE_MAX_ITEMS, capsuleRole, isCapsuleOpen, serializeCapsule } from "@/lib/capsules";
import { itemSchema, sealItem } from "@/lib/capsule-routes";

// POST /api/capsules/:id/items — the owner or a contributor adds a note,
// photo, video or audio clip to a sealed capsule.
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const capsule = await prisma.timeCapsule.findUnique({ where: { id: params.id }, include: CAPSULE_INCLUDE });
  const role = capsule ? capsuleRole(capsule, user.id) : null;
  if (!capsule || (role !== "owner" && role !== "contributor")) return jsonError("Capsule not found", 404);
  if (isCapsuleOpen(capsule)) return jsonError("This capsule has already opened.", 409);
  if (capsule.items.length >= CAPSULE_MAX_ITEMS) return jsonError(`A capsule can hold up to ${CAPSULE_MAX_ITEMS} things.`, 422);
  const parsed = itemSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Add a note, photo, video or audio clip.", 422);
  const sealed = sealItem(user.id, parsed.data);
  if (typeof sealed === "string") return jsonError(sealed, 422);
  await prisma.capsuleItem.create({ data: { capsuleId: capsule.id, addedById: user.id, ...sealed } });
  const updated = await prisma.timeCapsule.findUnique({ where: { id: capsule.id }, include: CAPSULE_INCLUDE });
  return jsonOk({ capsule: serializeCapsule(updated!, user.id) }, 201);
});
