import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({
  name: z.string().trim().min(1).max(60),
  description: z.string().trim().max(255).optional(),
});

/** Starts a channel: you post, people who join read along. */
export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("A channel needs a name", 422);
  const conversation = await prisma.conversation.create({
    data: {
      isGroup: true,
      isChannel: true,
      name: parsed.data.name,
      description: parsed.data.description || null,
      participants: { create: [{ userId: user.id, role: "owner" }] },
    },
  });
  return jsonOk({ conversationId: conversation.id }, 201);
});
