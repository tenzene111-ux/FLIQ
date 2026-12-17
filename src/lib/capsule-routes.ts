import { z } from "zod";
import { prisma } from "@/lib/db";
import { isOwnR2Upload, deleteR2Upload } from "@/lib/r2";
import {
  CAPSULE_ITEM_KINDS,
  CAPSULE_MAX_LEAD_MS,
  CAPSULE_MAX_PEOPLE,
  CAPSULE_MIN_LEAD_MS,
  CAPSULE_ROLES,
  type CapsuleItemKind,
  type CapsuleRole,
  openText,
  sealText,
} from "@/lib/capsules";

// Website-only helpers for the /api/capsules routes (the parts that touch
// storage). The rules shared with the AWS API live in capsules.ts.

export const itemSchema = z.object({
  kind: z.enum(CAPSULE_ITEM_KINDS),
  text: z.string().max(2000).optional(),
  url: z.string().url().optional(),
});
export const personSchema = z.object({
  username: z.string().trim().min(1).max(40),
  role: z.enum(CAPSULE_ROLES).default("recipient"),
});

export function checkUnlockAt(value: string): Date | string {
  const unlockAt = new Date(value);
  const lead = unlockAt.getTime() - Date.now();
  if (Number.isNaN(lead) || lead < CAPSULE_MIN_LEAD_MS) return "Pick a time at least 1 hour from now.";
  if (lead > CAPSULE_MAX_LEAD_MS) return "Pick a date within 25 years.";
  return unlockAt;
}

export type PersonInput = { username: string; role: CapsuleRole };
export type ItemInput = { kind: CapsuleItemKind; text?: string; url?: string };

/**
 * Finds the invited people, leaving out the owner and anyone either side has
 * blocked. A person named twice keeps the last role given.
 */
export async function resolvePeople(ownerId: string, people: PersonInput[]) {
  const roles = new Map<string, CapsuleRole>();
  for (const p of people) roles.set(p.username.replace(/^@/, "").trim().toLowerCase(), p.role);
  const names = [...roles.keys()].filter(Boolean).slice(0, CAPSULE_MAX_PEOPLE);
  if (names.length === 0) return [];
  const users = await prisma.user.findMany({
    where: {
      username: { in: names, mode: "insensitive" },
      id: { not: ownerId },
      blockedBy: { none: { blockedId: ownerId } },
      blocking: { none: { blockerId: ownerId } },
    },
    select: { id: true, username: true },
  });
  return users.map((u) => ({ userId: u.id, username: u.username, role: roles.get(u.username.toLowerCase()) ?? "recipient" }));
}

/**
 * Checks one item and seals it. Files must be this person's own capsule
 * uploads (POST /api/uploads/direct with kind "capsule").
 */
export function sealItem(userId: string, item: ItemInput): { kind: CapsuleItemKind; bodyEnc: string } | string {
  if (item.kind === "text") {
    const text = item.text?.trim();
    if (!text) return "Write something in the note.";
    if (text.length > 2000) return "Notes can be up to 2,000 characters.";
    return { kind: "text", bodyEnc: sealText(text) };
  }
  if (!item.url || !isOwnR2Upload(item.url, "capsules", userId)) return "Upload the file again.";
  return { kind: item.kind, bodyEnc: sealText(item.url) };
}

/** Removes the stored files behind these items (best effort). */
export async function deleteItemFiles(items: { kind: string; bodyEnc: string }[]) {
  await Promise.all(
    items
      .filter((i) => i.kind !== "text")
      .map((i) => openText(i.bodyEnc))
      .filter((url): url is string => Boolean(url))
      .map((url) => deleteR2Upload(url)),
  );
}

/** Tells newly invited people about a capsule (it still stays sealed). */
export async function notifyInvited(capsule: { id: string; ownerId: string; title: string }, people: { userId: string; role: string }[]) {
  if (people.length === 0) return;
  await prisma.notification.createMany({
    data: people.map((p) => ({
      recipientId: p.userId,
      actorId: capsule.ownerId,
      type: p.role === "contributor" ? "capsule_collab" : "capsule_invite",
      capsuleId: capsule.id,
      commentText: capsule.title,
    })),
  });
}

/** Tells a sealed capsule's people that it won't open after all. */
export async function notifyCancelled(capsule: { title: string }, memberIds: string[], actorId: string | null) {
  if (memberIds.length === 0) return;
  await prisma.notification.createMany({
    data: memberIds.map((id) => ({ recipientId: id, actorId, type: "capsule_cancelled", commentText: capsule.title })),
  });
}

/**
 * Before an account is deleted: capsules it made go with it (their sealed
 * ones are cancelled, and the invited people are told), and the files it
 * made or added are removed from storage.
 */
export async function beforeAccountDeleted(userId: string) {
  const sealed = await prisma.timeCapsule.findMany({
    where: { ownerId: userId, unlockedAt: null },
    select: { title: true, members: { select: { userId: true } } },
  });
  for (const c of sealed) {
    await notifyCancelled(c, c.members.map((m) => m.userId), null).catch(() => {});
  }
  await deleteCapsuleFilesOf(userId);
}

/** Removes the files in capsules this person made or added to. */
export async function deleteCapsuleFilesOf(userId: string) {
  const items = await prisma.capsuleItem.findMany({
    where: { OR: [{ addedById: userId }, { capsule: { ownerId: userId } }], kind: { not: "text" } },
    select: { kind: true, bodyEnc: true },
  });
  await deleteItemFiles(items);
}
