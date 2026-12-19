import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAdmin, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({ action: z.enum(["hide", "restore"]) });

export const POST = withAdmin<{ id: string }>(async (req, { params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid action", 422);
  const comment = await prisma.comment
    .update({ where: { id: params.id }, data: { isHidden: parsed.data.action === "hide" } })
    .catch(() => null);
  if (!comment) return jsonError("Comment not found", 404);
  return jsonOk({ comment: { id: comment.id, isHidden: comment.isHidden } });
});
