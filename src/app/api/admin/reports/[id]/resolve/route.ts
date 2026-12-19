import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAdmin, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({ status: z.enum(["reviewing", "resolved", "pending"]), alsoIds: z.array(z.string()).max(300).optional() });

// Updates one report, plus any other reports about the same item (alsoIds),
// so a moderator handles an item once rather than report by report.
export const POST = withAdmin<{ id: string }>(async (req, { params }) => {
  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Invalid status", 422);

  const ids = [params.id, ...(parsed.data.alsoIds ?? [])];
  const updated = await prisma.report.updateMany({
    where: { id: { in: ids } },
    data: { status: parsed.data.status, resolvedAt: parsed.data.status === "resolved" ? new Date() : null },
  });

  if (updated.count === 0) return jsonError("Report not found", 404);
  return jsonOk({ updated: updated.count });
});
