import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { canWatchStory, storyRootOf } from "./choices.js";

export const saveSchema = z.object({
  choices: z
    .array(z.object({ from: z.string().min(1), to: z.string().min(1), label: z.string().max(200) }))
    .max(60),
  scenes: z
    .array(
      z.object({
        videoId: z.string().min(1),
        showAt: z.number().nullish(),
        countdown: z.number().nullish(),
        defaultTo: z.string().nullish(),
        endingTitle: z.string().max(200).nullish(),
      }),
    )
    .max(80)
    .default([]),
});

export const pickSchema = z.object({ choiceId: z.string().min(1) });
export const progressSchema = z.object({
  action: z.enum(["start", "restart", "end"]),
  videoId: z.string().optional(),
});

/**
 * Finds the story [videoId] belongs to and checks [viewerId] can watch it.
 * Returns the root video, or null (as "not found") when there's no story or
 * the viewer can't see it.
 */
export async function watchableStory(videoId: string, viewerId: string | null) {
  const rootId = await storyRootOf(videoId);
  if (!rootId) return null;
  const root = await prisma.video.findUnique({
    where: { id: rootId },
    select: { id: true, userId: true, status: true, privacy: true },
  });
  if (!root || !(await canWatchStory(root, viewerId))) return null;
  return root;
}
