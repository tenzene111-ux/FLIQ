import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { getEligibility } from "@/lib/creator-money";

const schema = z.object({ confirmAdult: z.literal(true) });

export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("You must be 18 or older to join", 422);
  const { eligible } = await getEligibility(user.id);
  if (!eligible) return jsonError("You don't meet the requirements yet", 403);
  await prisma.creatorAccount.upsert({
    where: { userId: user.id },
    create: { userId: user.id, ageConfirmedAt: new Date() },
    update: {},
  });
  return jsonOk({ ok: true });
});
