import { z } from "zod";

// A full address (R2 in production) or a site path (local uploads in development).
const fileUrl = z.string().max(2048).refine((v) => v.startsWith("/") || /^https?:\/\//.test(v), "Not a file address");

/** What Admin → Gifts may set on a gift. */
export const giftSchema = z.object({
  name: z.string().trim().min(1).max(40),
  emoji: z.string().trim().min(1).max(16),
  coinCost: z.number().int().min(1).max(1_000_000),
  tier: z.number().int().min(1).max(4).nullable().optional(),
  animationUrl: fileUrl.nullable().optional(),
  soundUrl: fileUrl.nullable().optional(),
  iconUrl: fileUrl.nullable().optional(),
  active: z.boolean().optional(),
});
