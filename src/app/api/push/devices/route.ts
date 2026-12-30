import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

// The phone app registers its Firebase push token here after sign-in, and
// removes it on sign-out. A token belongs to one phone, so it moves to
// whoever signed in on that phone last.

const schema = z.object({ token: z.string().min(20).max(4096), platform: z.enum(["android", "ios"]) });

export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid push token", 422);
  const { token, platform } = parsed.data;
  await prisma.pushDevice.upsert({
    where: { token },
    create: { token, platform, userId: user.id },
    update: { platform, userId: user.id },
  });
  // Keep the list short: a person rarely has more than a few phones.
  const old = await prisma.pushDevice.findMany({
    where: { userId: user.id },
    orderBy: { lastSeenAt: "desc" },
    skip: 10,
    select: { id: true },
  });
  if (old.length) await prisma.pushDevice.deleteMany({ where: { id: { in: old.map((d) => d.id) } } });
  return jsonOk({ ok: true });
});

export const DELETE = withAuth(async (req, { user }) => {
  const body = (await req.json().catch(() => null)) as { token?: unknown } | null;
  if (typeof body?.token !== "string") return jsonError("Invalid push token", 422);
  await prisma.pushDevice.deleteMany({ where: { token: body.token, userId: user.id } });
  return jsonOk({ ok: true });
});
