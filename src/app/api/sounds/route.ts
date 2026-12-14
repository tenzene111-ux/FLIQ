import { NextRequest } from "next/server";
import { z } from "zod";
import { prisma } from "@/lib/db";
import { getCurrentUser } from "@/lib/auth";
import { checkRateLimit, jsonError, jsonOk, withAuth, withErrorHandling } from "@/lib/api";
import { serializeSound } from "@/lib/serialize";
import { isOwnR2Upload } from "@/lib/r2";
import { ALLOWED_AUDIO_TYPES, MAX_AUDIO_BYTES, getStorage } from "@/lib/storage";

/**
 * The sound library, most used first. ?q= searches titles and artists;
 * ?mine=1 lists the sounds the signed-in person uploaded (newest first).
 */
export const GET = withErrorHandling(async (req: NextRequest) => {
  const q = req.nextUrl.searchParams.get("q")?.trim().slice(0, 60) || "";
  const mine = req.nextUrl.searchParams.get("mine") === "1";
  const me = mine ? await getCurrentUser() : null;
  if (mine && !me) return jsonOk({ sounds: [] });

  const sounds = await prisma.sound.findMany({
    where: {
      ...(me ? { ownerId: me.id, isOriginal: false } : {}),
      ...(q
        ? { OR: [{ title: { contains: q, mode: "insensitive" } }, { artist: { contains: q, mode: "insensitive" } }] }
        : {}),
    },
    include: { _count: { select: { videos: true } } },
    orderBy: me ? { createdAt: "desc" } : { videos: { _count: "desc" } },
    take: 100,
  });

  return jsonOk({
    sounds: sounds.map((s) => ({ ...serializeSound(s), videoCount: s._count.videos })),
  });
});

const schema = z.object({
  title: z.string().trim().min(1, "Give your sound a name").max(80),
  duration: z.coerce.number().int().min(1).max(600).default(30),
  audioUrl: z.string().url().optional(),
});

/**
 * Upload your own sound for anyone to use. Send JSON with an audioUrl from
 * POST /api/uploads/direct {kind:"sound"} (Cloudflare R2), or a multipart
 * form with the audio as "file" when direct uploads are off.
 */
export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, `sound-upload:${user.id}`, 10, 60 * 60_000))) {
    return jsonError("You've uploaded a lot of sounds. Try again later.", 429);
  }

  let fields: Record<string, unknown>;
  let file: File | null = null;
  if ((req.headers.get("content-type") || "").includes("multipart/form-data")) {
    const form = await req.formData().catch(() => null);
    if (!form) return jsonError("Couldn't read the upload", 422);
    const f = form.get("file");
    file = f instanceof File ? f : null;
    fields = { title: form.get("title"), duration: form.get("duration") ?? undefined };
  } else {
    fields = (await req.json().catch(() => null)) ?? {};
  }

  const parsed = schema.safeParse(fields);
  if (!parsed.success) return jsonError(parsed.error.issues[0]?.message ?? "Check the sound details", 422);
  const { title, duration } = parsed.data;

  let audioUrl: string;
  if (file) {
    const type = file.type.split(";")[0];
    if (!ALLOWED_AUDIO_TYPES.includes(type)) return jsonError("Unsupported sound type", 415);
    if (file.size > MAX_AUDIO_BYTES) return jsonError("That sound file is too large (20 MB max)", 413);
    const ext = type === "audio/mpeg" ? "mp3" : type.includes("mp4") || type.includes("m4a") ? "m4a" : type.split("/")[1];
    const saved = await getStorage().upload(Buffer.from(await file.arrayBuffer()), { folder: "sounds", ext, contentType: type });
    audioUrl = saved.url;
  } else if (parsed.data.audioUrl && isOwnR2Upload(parsed.data.audioUrl, "sounds", user.id)) {
    audioUrl = parsed.data.audioUrl;
  } else {
    return jsonError("Upload the sound file first", 422);
  }

  const sound = await prisma.sound.create({
    data: {
      title,
      artist: user.displayName || user.username,
      coverUrl: user.avatarUrl || "/icon-512.png",
      audioUrl,
      duration,
      isOriginal: false,
      ownerId: user.id,
    },
  });
  return jsonOk({ sound: { ...serializeSound(sound), videoCount: 0 } }, 201);
});
