import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({ option: z.number().int().min(0).max(3) });

/** Votes in a video's poll. One vote per person; it can't be changed. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick an option", 422);
  const poll = await prisma.videoPoll.findUnique({ where: { videoId: params.id } });
  if (!poll || poll.kind !== "poll") return jsonError("This video has no poll", 404);
  const option = parsed.data.option;
  if (option >= poll.options.length) return jsonError("Pick an option", 422);

  const existing = await prisma.pollVote.findUnique({ where: { pollId_userId: { pollId: poll.id, userId: user.id } } });
  if (!existing) {
    try {
      await prisma.$transaction([
        prisma.pollVote.create({ data: { pollId: poll.id, userId: user.id, option } }),
        // Postgres arrays count from 1.
        prisma.$executeRaw`UPDATE "VideoPoll" SET "counts"[${option + 1}] = COALESCE("counts"[${option + 1}], 0) + 1 WHERE "id" = ${poll.id}`,
      ]);
    } catch {
      // Voted twice at once: the first one counts.
    }
  }
  const fresh = await prisma.videoPoll.findUniqueOrThrow({ where: { id: poll.id } });
  return jsonOk({
    counts: fresh.options.map((_, i) => fresh.counts[i] ?? 0),
    myVote: existing?.option ?? option,
  });
});
