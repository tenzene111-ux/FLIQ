import { z } from "zod";
import { type Verdict, blockedMessage, moderateImages } from "@/lib/moderation";
import { isOwnR2Upload } from "@/lib/r2";

// Photos and stickers in comments, shared by the website's comments route and
// the AWS API's. A comment has text, a photo or a sticker (or text with one).

/** The sticker set. The pictures are public/stickers/<id>.svg (the phone app has its own copy). */
export const COMMENT_STICKERS = [
  "laugh",
  "love",
  "wow",
  "cry",
  "cool",
  "angry",
  "heart",
  "fire",
  "star",
  "lol",
  "yes",
  "nice",
  "tashi-delek",
  "kadrinche",
];

export const commentSchema = z
  .object({
    text: z.string().max(500).default(""),
    parentId: z.string().optional().nullable(),
    photoUrl: z.string().max(1000).optional().nullable(),
    sticker: z.string().max(40).optional().nullable(),
  })
  .refine((c) => c.text.length > 0 || c.photoUrl || c.sticker);

type Media = { photoUrl?: string | null; sticker?: string | null };

/** Checks a new comment's photo or sticker: it must be ours, and the photo must pass the safety check. */
export async function checkCommentMedia(
  userId: string,
  c: Media,
): Promise<{ error: string } | { photoUrl: string | null; sticker: string | null; verdict: Verdict }> {
  if (c.photoUrl && c.sticker) return { error: "Send a photo or a sticker, not both" };
  if (c.sticker && !COMMENT_STICKERS.includes(c.sticker)) return { error: "Unknown sticker" };
  let verdict: Verdict = { verdict: "allow" };
  if (c.photoUrl) {
    if (!isOwnR2Upload(c.photoUrl, "comments", userId)) return { error: "Unknown photo upload" };
    verdict = await moderateImages([c.photoUrl]);
    if (verdict.verdict === "block") return { error: blockedMessage(verdict) };
  }
  return { photoUrl: c.photoUrl || null, sticker: c.sticker || null, verdict };
}

/** What a comment's notification says when there may be no text. */
export function commentSummary(c: Media & { text: string }) {
  return c.text.trim() || (c.photoUrl ? "sent a photo" : c.sticker ? "sent a sticker" : c.text);
}
