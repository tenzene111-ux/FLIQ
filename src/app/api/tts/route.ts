import { z } from "zod";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";

/** Voices the app offers (OpenAI's built-in voices). */
const VOICES = ["nova", "alloy", "echo", "shimmer", "fable", "onyx"] as const;

const Body = z.object({
  text: z.string().trim().min(1).max(300),
  voice: z.enum(VOICES).default("nova"),
});

/**
 * Text-to-speech for the phone app's editor: reads a short text aloud.
 * Returns the sound as base64 MP3. 503 when OPENAI_API_KEY isn't set.
 */
export const POST = withAuth(async (req, { user }) => {
  const key = process.env.OPENAI_API_KEY;
  if (!key) return jsonError("Text-to-speech isn't switched on yet", 503);
  if (!(await checkRateLimit(req, `tts:${user.id}`, 40, 60 * 60_000))) {
    return jsonError("You've made a lot of voices. Try again later.", 429);
  }
  const parsed = Body.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Write up to 300 characters", 422);

  const res = await fetch("https://api.openai.com/v1/audio/speech", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      model: "gpt-4o-mini-tts",
      voice: parsed.data.voice,
      input: parsed.data.text,
      response_format: "mp3",
    }),
  }).catch(() => null);
  if (!res?.ok) return jsonError("Couldn't make the voice. Try again.", 502);
  const audio = Buffer.from(await res.arrayBuffer());
  return jsonOk({ audio: audio.toString("base64"), format: "mp3" });
});
