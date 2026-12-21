import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { moveAll, InsufficientFundsError } from "./ledger.js";
import { getOrCreateWallet } from "./wallet.js";
import {
  COIN_PRICE,
  FREE_CALLS_PER_DAY,
  FREE_MESSAGES_PER_DAY,
  LANGUAGES,
  LANGUAGE_CODES,
  MAX_CHUNK_BYTES,
  MAX_CHUNK_SECONDS,
  MAX_MESSAGE_AUDIO_BYTES,
  MAX_SECONDS_PER_CALL,
  VOICES,
  isOwnMediaUrl,
  languageName,
  speak,
  startOfDayUtc,
  transcribe,
  translate,
  voiceOn,
  wavSeconds,
} from "./voice.js";

// FLIQ VOICE BRIDGE request handlers (/api/voice/...), shared by the website's
// route and the AWS API's controller.
//
//   GET    /voice                        languages, my settings, free uses left, whether AI is on
//   PATCH  /voice                        { speak?, hear?, audio?, voice? }
//   GET    /voice/calls/:callId          my and the other person's translation choices
//   PATCH  /voice/calls/:callId          { shareVoice?, subtitles?, audio?, speak?, hear? }
//   POST   /voice/calls/:callId/speech   { audio: base64 16-bit WAV } -> one translated line
//   GET    /voice/calls/:callId/captions ?after=ISO  lines said so far (backup for live updates)
//   POST   /voice/captions/:id/audio     the listener's translated AI voice for one line (MP3)
//   POST   /voice/messages/:id/translate { to? } translate (and write out) a chat message
//
// Nothing is translated unless the speaker shares their voice AND the listener
// turned subtitles on. Call audio is never stored; subtitles are deleted when
// the call ends.

export type Viewer = { id: string; isAdmin: boolean } | null;
const SIGN_IN = () => fail("Sign in to use FLIQ VOICE BRIDGE.", 401);
const NOT_FOUND = () => fail("Not found", 404);
const AI_OFF = () => fail("Translation isn't available right now. Try again later.", 503);

const lang = z.enum(LANGUAGE_CODES);
const settingsSchema = z.object({
  speak: lang.optional(),
  hear: lang.optional(),
  audio: z.boolean().optional(),
  voice: z.enum(VOICES).optional(),
});
const callSchema = z.object({
  shareVoice: z.boolean().optional(),
  subtitles: z.boolean().optional(),
  audio: z.boolean().optional(),
  speak: lang.optional(),
  hear: lang.optional(),
});
const speechSchema = z.object({ audio: z.string().min(100).max(MAX_CHUNK_BYTES) });
const translateSchema = z.object({ to: lang.optional() });

export function voiceRateLimit(method: string, path: string[], userId: string) {
  const [a, , c] = path;
  const hour = 60 * 60 * 1000;
  // Speech arrives every few seconds while someone talks.
  if (method === "POST" && a === "calls" && c === "speech") return { bucket: `voice-speech:${userId}`, limit: 1500, windowMs: hour };
  if (method === "POST" && a === "captions") return { bucket: `voice-tts:${userId}`, limit: 1500, windowMs: hour };
  if (method === "POST" && a === "messages") return { bucket: `voice-msg:${userId}`, limit: 120, windowMs: hour };
  if (method !== "GET") return { bucket: `voice-write:${userId}`, limit: 300, windowMs: hour };
  return null;
}

async function settingsOf(userId: string) {
  return (
    (await prisma.voiceSettings.findUnique({ where: { userId } })) ??
    prisma.voiceSettings.upsert({ where: { userId }, create: { userId }, update: {} })
  );
}

const settingsOut = (s: Awaited<ReturnType<typeof settingsOf>>) => ({
  speak: s.speak,
  hear: s.hear,
  audio: s.audio,
  voice: s.voice,
});

/** Calls I turned subtitles on in today without paying. */
async function freeCallsUsed(userId: string) {
  return prisma.callTranslation.count({ where: { userId, counted: true, paid: false, createdAt: { gte: startOfDayUtc() } } });
}

/** Chat messages I translated today without paying. */
async function freeMessagesUsed(userId: string) {
  return prisma.messageTranslationUse.count({ where: { userId, paid: false, createdAt: { gte: startOfDayUtc() } } });
}

async function allowance(userId: string) {
  const [calls, messages] = await Promise.all([freeCallsUsed(userId), freeMessagesUsed(userId)]);
  return {
    freeCallsLeft: Math.max(0, FREE_CALLS_PER_DAY - calls),
    freeMessagesLeft: Math.max(0, FREE_MESSAGES_PER_DAY - messages),
  };
}

// ---------- calls ----------

/** The call and the other person, if `me` is in it. */
async function callFor(callId: string, me: string) {
  const call = await prisma.call.findUnique({ where: { id: callId } });
  if (!call) return null;
  const people = await prisma.conversationParticipant.findMany({
    where: { conversationId: call.conversationId },
    select: { userId: true },
  });
  if (!people.some((p) => p.userId === me)) return null;
  const other = people.find((p) => p.userId !== me)?.userId ?? null;
  return { call, other };
}

/** Subtitles only live as long as the call. */
async function purgeEnded(callId?: string) {
  await prisma.callCaption.deleteMany({
    where: callId
      ? { callId, call: { status: { notIn: ["ringing", "active"] } } }
      : {
          OR: [
            { call: { status: { notIn: ["ringing", "active"] } } },
            { createdAt: { lt: new Date(Date.now() - 6 * 60 * 60 * 1000) } },
          ],
        },
  });
}

/** Run by the AWS API's timer: deletes the subtitles of calls that ended. */
export async function purgeEndedCallCaptions() {
  await purgeEnded();
}

type TRow = NonNullable<Awaited<ReturnType<typeof prisma.callTranslation.findUnique>>>;
const translationOut = (t: TRow | null) =>
  t
    ? {
        shareVoice: t.shareVoice,
        subtitles: t.subtitles,
        audio: t.audio,
        speak: t.speak,
        hear: t.hear,
        paid: t.paid,
        secondsUsed: Math.round(t.secondsUsed),
        secondsLeft: Math.max(0, Math.round(MAX_SECONDS_PER_CALL - t.secondsUsed)),
      }
    : null;

type Caption = NonNullable<Awaited<ReturnType<typeof prisma.callCaption.findUnique>>>;
const captionOut = (c: Caption) => ({
  id: c.id,
  callId: c.callId,
  speakerId: c.speakerId,
  listenerId: c.listenerId,
  fromLang: c.fromLang,
  toLang: c.toLang,
  text: c.text,
  translated: c.translated,
  seconds: c.seconds,
  createdAt: c.createdAt.toISOString(),
  label: "AI translation",
});

async function callState(callId: string, me: string, other: string | null) {
  const [mine, theirs] = await Promise.all([
    prisma.callTranslation.findUnique({ where: { callId_userId: { callId, userId: me } } }),
    other ? prisma.callTranslation.findUnique({ where: { callId_userId: { callId, userId: other } } }) : null,
  ]);
  return { mine, theirs };
}

async function calls(method: string, callId: string, action: string | undefined, me: string, body: unknown): Promise<Reply> {
  const found = await callFor(callId, me);
  if (!found) return NOT_FOUND();
  const { call, other } = found;
  const live = call.status === "ringing" || call.status === "active";

  if (!action && method === "GET") {
    await purgeEnded(callId);
    const { mine, theirs } = await callState(callId, me, other);
    const s = await settingsOf(me);
    return ok({
      callId,
      status: call.status,
      aiOn: await voiceOn(),
      settings: settingsOut(s),
      mine: translationOut(mine),
      theirs: translationOut(theirs)
        ? { shareVoice: theirs!.shareVoice, subtitles: theirs!.subtitles, speak: theirs!.speak, hear: theirs!.hear }
        : null,
      ...(await allowance(me)),
    });
  }

  if (!action && method === "PATCH") {
    if (!live) return fail("This call has ended", 410);
    const p = callSchema.safeParse(body);
    if (!p.success) return fail("Check your translation choices", 422);
    const s = await settingsOf(me);
    const existing = await prisma.callTranslation.findUnique({ where: { callId_userId: { callId, userId: me } } });
    const turningOn = p.data.subtitles === true && !existing?.subtitles;
    let paid = existing?.paid ?? false;
    // The first time subtitles go on in a call, it uses one of today's free
    // translated calls, or a coin. Off and on again in the same call is free.
    const firstTime = turningOn && !existing?.counted;
    if (turningOn && !(await voiceOn())) return AI_OFF();
    const mustPay = firstTime && (await freeCallsUsed(me)) >= FREE_CALLS_PER_DAY;
    if (mustPay) {
      const wallet = await getOrCreateWallet(me);
      if (wallet.balance < COIN_PRICE) {
        return fail(`You've used your ${FREE_CALLS_PER_DAY} free translated calls today. Each one now costs ${COIN_PRICE} coin.`, 402);
      }
      paid = true;
    }
    const data = {
      ...(p.data.shareVoice !== undefined ? { shareVoice: p.data.shareVoice } : {}),
      ...(p.data.subtitles !== undefined ? { subtitles: p.data.subtitles } : {}),
      ...(p.data.audio !== undefined ? { audio: p.data.audio } : {}),
      speak: p.data.speak ?? existing?.speak ?? s.speak,
      hear: p.data.hear ?? existing?.hear ?? s.hear,
      paid,
      ...(firstTime ? { counted: true } : {}),
    };
    try {
      const row = await prisma.$transaction(async (tx) => {
        const r = await tx.callTranslation.upsert({
          where: { callId_userId: { callId, userId: me } },
          create: { callId, userId: me, audio: s.audio, ...data },
          update: data,
        });
        if (mustPay) await moveAll(tx, [{ userId: me, currency: "coins", amount: -COIN_PRICE, kind: "ai_translation", refId: r.id }]);
        return r;
      });
      // Languages chosen in a call become the person's defaults.
      if (p.data.speak || p.data.hear) {
        await prisma.voiceSettings.update({
          where: { userId: me },
          data: { ...(p.data.speak ? { speak: p.data.speak } : {}), ...(p.data.hear ? { hear: p.data.hear } : {}) },
        });
      }
      const { theirs } = await callState(callId, me, other);
      return ok({
        mine: translationOut(row),
        theirs: theirs ? { shareVoice: theirs.shareVoice, subtitles: theirs.subtitles, speak: theirs.speak, hear: theirs.hear } : null,
        ...(await allowance(me)),
      });
    } catch (e) {
      if (e instanceof InsufficientFundsError) {
        return fail(`You've used your ${FREE_CALLS_PER_DAY} free translated calls today. Each one now costs ${COIN_PRICE} coin.`, 402);
      }
      throw e;
    }
  }

  if (action === "captions" && method === "GET") {
    await purgeEnded(callId);
    const rows = await prisma.callCaption.findMany({
      where: { callId, OR: [{ speakerId: me }, { listenerId: me }] },
      orderBy: { createdAt: "asc" },
      take: 100,
    });
    return ok({ captions: rows.map(captionOut) });
  }

  if (action === "speech" && method === "POST") {
    if (call.status !== "active") return fail("Translation works once the call is answered", 409);
    if (!other) return NOT_FOUND();
    const p = speechSchema.safeParse(body);
    if (!p.success) return fail("Send a short piece of speech", 422);
    const { mine, theirs } = await callState(callId, me, other);
    // The speaker must have chosen to share their voice, and the listener must
    // want subtitles. Otherwise nothing is sent to the AI.
    if (!mine?.shareVoice) return fail("Turn on \"Translate my voice\" first", 403);
    if (!theirs?.subtitles) return fail("The other person hasn't turned subtitles on", 409);
    if (theirs.secondsUsed >= MAX_SECONDS_PER_CALL) return fail("This call has used its 30 minutes of translation", 429);
    const audio = Buffer.from(p.data.audio, "base64");
    const seconds = wavSeconds(audio);
    if (seconds === null) return fail("Send the speech as a WAV file", 415);
    if (seconds > MAX_CHUNK_SECONDS + 0.5) return fail("That piece of speech is too long", 413);
    if (seconds < 0.3) return ok({ caption: null });
    if (!(await voiceOn())) return AI_OFF();

    const words = await transcribe(audio, { filename: "speech.wav", type: "audio/wav", language: mine.speak, seconds });
    if (words === null) return AI_OFF();
    // The audio is dropped here: it is never saved.
    await prisma.callTranslation.update({ where: { id: theirs.id }, data: { secondsUsed: { increment: seconds } } });
    if (!words) return ok({ caption: null });
    const t = await translate(words, theirs.hear, mine.speak);
    if (!t) return AI_OFF();
    const c = await prisma.callCaption.create({
      data: {
        callId,
        speakerId: me,
        listenerId: other,
        fromLang: mine.speak,
        toLang: theirs.hear,
        text: words,
        translated: t.text,
        seconds,
      },
    });
    return ok({ caption: captionOut(c) });
  }

  return NOT_FOUND();
}

async function captionAudio(captionId: string, me: string): Promise<Reply> {
  const c = await prisma.callCaption.findUnique({ where: { id: captionId }, include: { call: { select: { status: true } } } });
  if (!c || c.listenerId !== me) return NOT_FOUND();
  if (c.call.status !== "active") return fail("This call has ended", 410);
  const t = await prisma.callTranslation.findUnique({ where: { callId_userId: { callId: c.callId, userId: me } } });
  if (!t?.subtitles || !t.audio) return fail("Turn on the translated voice first", 403);
  const s = await settingsOf(me);
  const mp3 = await speak(c.translated, s.voice);
  if (!mp3) return AI_OFF();
  return ok({
    audio: mp3.toString("base64"),
    format: "mp3",
    label: `AI voice · translated from ${languageName(c.fromLang)}`,
  });
}

// ---------- chat messages ----------

async function translateMessage(messageId: string, me: string, body: unknown): Promise<Reply> {
  const p = translateSchema.safeParse(body ?? {});
  if (!p.success) return fail("Pick a language", 422);
  const m = await prisma.message.findUnique({ where: { id: messageId } });
  if (!m || m.isDeleted) return NOT_FOUND();
  // Only people in the chat can translate its messages.
  const member = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: m.conversationId, userId: me } },
  });
  if (!member) return NOT_FOUND();
  const voice = m.type === "audio";
  if (!voice && !m.text?.trim()) return fail("There's nothing to translate in this message", 422);
  if (voice && (!m.mediaUrl || !isOwnMediaUrl(m.mediaUrl))) return fail("This voice message can't be translated", 422);

  const to = p.data.to ?? (await settingsOf(me)).hear;
  const cached = await prisma.messageTranslation.findUnique({ where: { messageId_lang: { messageId, lang: to } } });
  if (cached) return ok({ translation: messageOut(cached), ...(await allowance(me)) });

  if (!(await voiceOn())) return AI_OFF();
  const mustPay = (await freeMessagesUsed(me)) >= FREE_MESSAGES_PER_DAY;
  if (mustPay) {
    const wallet = await getOrCreateWallet(me);
    if (wallet.balance < COIN_PRICE) {
      return fail(`You've used your ${FREE_MESSAGES_PER_DAY} free translations today. Each one now costs ${COIN_PRICE} coin.`, 402);
    }
  }

  let transcript: string | null = null;
  let source = m.text ?? "";
  if (voice) {
    const res = await fetch(m.mediaUrl!, { signal: AbortSignal.timeout(20_000) }).catch(() => null);
    if (!res?.ok) return fail("Couldn't open this voice message", 502);
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > MAX_MESSAGE_AUDIO_BYTES) return fail("This voice message is too long to translate", 413);
    const type = (res.headers.get("content-type") ?? "audio/mp4").split(";")[0];
    const ext = type.includes("mpeg") ? "mp3" : type.includes("wav") ? "wav" : type.includes("ogg") ? "ogg" : type.includes("webm") ? "webm" : "m4a";
    // About 16 kB a second for phone voice notes: a fair cost estimate.
    transcript = await transcribe(buf, { filename: `voice.${ext}`, type, seconds: buf.length / 16_000 });
    if (transcript === null) return AI_OFF();
    if (!transcript) return fail("No speech was found in this voice message", 422);
    source = transcript;
  }
  const t = await translate(source, to);
  if (!t) return AI_OFF();

  try {
    const row = await prisma.$transaction(async (tx) => {
      const r = await tx.messageTranslation.upsert({
        where: { messageId_lang: { messageId, lang: to } },
        create: { messageId, lang: to, transcript, text: t.text, fromLang: t.fromLang === "auto" ? null : t.fromLang },
        update: {},
      });
      await tx.messageTranslationUse.create({ data: { userId: me, messageId, paid: mustPay } });
      if (mustPay) await moveAll(tx, [{ userId: me, currency: "coins", amount: -COIN_PRICE, kind: "ai_translation", refId: r.id }]);
      return r;
    });
    return ok({ translation: messageOut(row), ...(await allowance(me)) });
  } catch (e) {
    if (e instanceof InsufficientFundsError) {
      return fail(`You've used your ${FREE_MESSAGES_PER_DAY} free translations today. Each one now costs ${COIN_PRICE} coin.`, 402);
    }
    throw e;
  }
}

type MT = NonNullable<Awaited<ReturnType<typeof prisma.messageTranslation.findUnique>>>;
const messageOut = (t: MT) => ({
  messageId: t.messageId,
  lang: t.lang,
  fromLang: t.fromLang,
  transcript: t.transcript,
  text: t.text,
  label: "AI translation",
});

// ---------- entry ----------

export async function voice(method: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  const me = viewer?.id ?? null;
  if (!me) return SIGN_IN();
  const [a, id, action] = path;

  if (!a && method === "GET") {
    const s = await settingsOf(me);
    return ok({
      languages: LANGUAGES.map(([code, name]) => ({ code, name })),
      voices: VOICES,
      settings: settingsOut(s),
      aiOn: await voiceOn(),
      freeCallsPerDay: FREE_CALLS_PER_DAY,
      freeMessagesPerDay: FREE_MESSAGES_PER_DAY,
      coinPrice: COIN_PRICE,
      maxMinutesPerCall: MAX_SECONDS_PER_CALL / 60,
      ...(await allowance(me)),
    });
  }
  if (!a && method === "PATCH") {
    const p = settingsSchema.safeParse(body);
    if (!p.success) return fail("Check your language choices", 422);
    await settingsOf(me);
    const s = await prisma.voiceSettings.update({ where: { userId: me }, data: p.data });
    return ok({ settings: settingsOut(s) });
  }
  if (a === "calls" && id) return calls(method, id, action, me, body);
  if (a === "captions" && id && action === "audio" && method === "POST") return captionAudio(id, me);
  if (a === "messages" && id && action === "translate" && method === "POST") return translateMessage(id, me, body);
  return NOT_FOUND();
}
