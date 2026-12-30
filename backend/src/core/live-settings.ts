import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";

// What the host can change while they're LIVE, like TikTok's LIVE settings:
// comments, slow mode, blocked words, gifts and guests. The chat, gift and
// guest routes read the same columns, so a change counts from the next request.

const MAX_WORDS = 50;

const settingsSchema = z
  .object({
    commentsOn: z.boolean(),
    giftsEnabled: z.boolean(),
    guestsEnabled: z.boolean(),
    slowModeSeconds: z.number().int().min(0).max(300),
    blockedKeywords: z.array(z.string().trim().min(1).max(40)).max(MAX_WORDS),
  })
  .partial();

const SELECT = { userId: true, status: true, commentsOn: true, giftsEnabled: true, guestsEnabled: true, slowModeSeconds: true, blockedKeywords: true } as const;
type Row = { commentsOn: boolean; giftsEnabled: boolean; guestsEnabled: boolean; slowModeSeconds: number; blockedKeywords: string };

const view = (s: Row) => ({
  settings: {
    commentsOn: s.commentsOn,
    giftsEnabled: s.giftsEnabled,
    guestsEnabled: s.guestsEnabled,
    slowModeSeconds: s.slowModeSeconds,
    blockedKeywords: JSON.parse(s.blockedKeywords || "[]") as string[],
  },
});

/** GET reads and PATCH changes a LIVE's settings (/api/live/:id/settings). Host only. */
export async function liveSettings(method: string, liveStreamId: string, me: string, body: unknown): Promise<Reply> {
  const stream = await prisma.liveStream.findUnique({ where: { id: liveStreamId }, select: SELECT });
  if (!stream) return fail("Live stream not found", 404);
  if (stream.userId !== me) return fail("Only the host can change these settings", 403);
  if (method === "GET") return ok(view(stream));
  if (stream.status === "ended") return fail("This live has ended", 400);
  const parsed = settingsSchema.safeParse(body);
  if (!parsed.success) return fail(`Those settings aren't valid. You can block up to ${MAX_WORDS} words, each up to 40 letters.`, 422);
  const { blockedKeywords, ...rest } = parsed.data;
  const words = blockedKeywords && [...new Set(blockedKeywords.map((w) => w.toLowerCase()))];
  const saved = await prisma.liveStream.update({
    where: { id: liveStreamId },
    data: { ...rest, ...(words ? { blockedKeywords: JSON.stringify(words) } : {}) },
    select: SELECT,
  });
  return ok(view(saved));
}
