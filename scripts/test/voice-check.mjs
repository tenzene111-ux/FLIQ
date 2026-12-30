// Checks FLIQ VOICE BRIDGE against a running website or API: languages and
// settings, nothing is translated unless the speaker shares their voice AND
// the listener wants subtitles, only people in the call can see or send
// anything, subtitles arrive translated and labelled AI, the translated AI
// voice is only for the listener and says it's AI, free translated calls run
// out then cost a coin, subtitles are deleted when the call ends, and chat
// messages (text and voice) translate only for people in the chat.
//   WEBSITE=http://localhost:3000 node scripts/test/voice-check.mjs
//   EXPECT_AI=1 also checks real translation (server started with the fake
//   OpenAI: scripts/test/fake-openai.mjs on port 54324, and the fake R2 from
//   scripts/test/fake-cloudflare.mjs on port 54322).
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const EXPECT_AI = process.env.EXPECT_AI === "1";
const FAKE_AI = process.env.FAKE_OPENAI || "http://localhost:54324";
const R2 = process.env.FAKE_R2 || "http://localhost:54322";
const R2_PUBLIC = process.env.R2_PUBLIC_URL || `${R2}/public`;
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

// Sign-in allows 20 tries a minute from one address, so wait when it's busy.
async function signIn(identifier) {
  for (let attempt = 0; attempt < 12; attempt++) {
    const res = await fetch(`${WEBSITE}/api/auth/login`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
      body: JSON.stringify({ identifier, password: "Password123!" }),
    });
    if (res.status === 429) {
      await new Promise((r) => setTimeout(r, 10_000));
      continue;
    }
    const data = await json(res);
    if (!data.token) throw new Error(`Couldn't sign in as ${identifier} (${res.status})`);
    return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
  }
  throw new Error(`Sign-in stayed busy for ${identifier}`);
}
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api/voice${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
};
const aiCalls = async () => (EXPECT_AI ? await (await fetch(`${FAKE_AI}/_test/calls`)).json() : {});

/** A 16 kHz mono 16-bit WAV of `seconds`, with the words the fake AI "hears". */
function wav(seconds, words = "") {
  const samples = Math.round(16000 * seconds);
  const data = Buffer.alloc(samples * 2);
  if (words) Buffer.from(`SAY:${words}|`, "utf8").copy(data, 0);
  const h = Buffer.alloc(44);
  h.write("RIFF", 0);
  h.writeUInt32LE(36 + data.length, 4);
  h.write("WAVE", 8);
  h.write("fmt ", 12);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(16000, 24);
  h.writeUInt32LE(32000, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(16, 34);
  h.write("data", 36);
  h.writeUInt32LE(data.length, 40);
  return Buffer.concat([h, data]).toString("base64");
}

const demo = await signIn("demo@fliq.app"); // speaks Spanish
const noah = await signIn("noah@fliq.app"); // wants English subtitles
const ava = await signIn("ava@fliq.app"); // not in the call
const tag = Date.now().toString(36);

const chat = await db.conversation.create({
  data: { participants: { create: [{ userId: demo.user.id }, { userId: noah.user.id }] } },
});
const ringing = await db.call.create({ data: { conversationId: chat.id, callerId: demo.user.id, type: "video" } });
await db.callTranslation.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] }, createdAt: { gte: new Date(Date.now() - 86400000 * 2) } } });
await db.messageTranslationUse.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });
await db.voiceSettings.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });

// ---------- signed out, settings ----------
const out = await call(null, "GET", "");
check(out.status === 401, "signed out: VOICE BRIDGE needs sign-in");
if (WEBSITE.includes(":4000")) check(out.servedBy === "fliq-api", "the AWS API answers VOICE BRIDGE itself");

const home = await call(demo, "GET", "");
check(home.status === 200 && home.data.languages?.some((l) => l.code === "ne" && l.name === "Nepali"), "the languages list includes Nepali");
check(home.data.settings?.speak === "en" && home.data.settings?.audio === false, "defaults: English, no AI voice");
check(home.data.freeCallsLeft === 3 && home.data.freeMessagesLeft === 3, "3 free translated calls and 3 free message translations a day");
check(home.data.aiOn === EXPECT_AI, `AI shows as ${EXPECT_AI ? "on" : "off"}`);
check((await call(demo, "PATCH", "", { speak: "xx" })).status === 422, "an unknown language is refused");
const set = await call(demo, "PATCH", "", { speak: "es", hear: "es", voice: "alloy" });
check(set.status === 200 && set.data.settings.speak === "es" && set.data.settings.voice === "alloy", "demo sets Spanish and a voice");

// ---------- the call: who can see it ----------
check((await call(ava, "GET", `/calls/${ringing.id}`)).status === 404, "someone outside the call can't see its translation");
check((await call(ava, "PATCH", `/calls/${ringing.id}`, { shareVoice: true })).status === 404, "someone outside the call can't change it");
const st = await call(noah, "GET", `/calls/${ringing.id}`);
check(st.status === 200 && st.data.mine === null && st.data.theirs === null, "nothing is on until someone turns it on");

// Sharing your voice is a choice of the speaker alone, and free.
const share = await call(demo, "PATCH", `/calls/${ringing.id}`, { shareVoice: true });
check(share.status === 200 && share.data.mine.shareVoice === true && share.data.mine.speak === "es", "demo shares their voice (speaking Spanish)");
check(share.data.freeCallsLeft === 3, "sharing your voice doesn't use a free call");

// Speech before the call is answered is refused.
check((await call(demo, "POST", `/calls/${ringing.id}/speech`, { audio: wav(1, "hola") })).status === 409, "no speech before the call is answered");
await db.call.update({ where: { id: ringing.id }, data: { status: "active", answeredAt: new Date() } });
const live = ringing;

// Speech without the listener wanting subtitles goes nowhere.
const before = await aiCalls();
const noSubs = await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(1, "hola") });
check(noSubs.status === 409, "nothing is translated until the listener turns subtitles on");
check(!EXPECT_AI || (await aiCalls()).transcriptions === before.transcriptions, "no audio was sent to the AI");

if (!EXPECT_AI) {
  const subsOff = await call(noah, "PATCH", `/calls/${live.id}`, { subtitles: true });
  check(subsOff.status === 503, "with no AI set up, subtitles say translation isn't available");
}

if (EXPECT_AI) {
  // Noah turns subtitles on: uses one free call.
  const subs = await call(noah, "PATCH", `/calls/${live.id}`, { subtitles: true, audio: true, hear: "en" });
  check(subs.status === 200 && subs.data.mine.subtitles && subs.data.theirs?.shareVoice === true, "noah turns subtitles on and sees demo shares their voice");
  check(subs.data.freeCallsLeft === 2, "turning subtitles on uses one free translated call");
  const again = await call(noah, "PATCH", `/calls/${live.id}`, { subtitles: false });
  const again2 = await call(noah, "PATCH", `/calls/${live.id}`, { subtitles: true });
  check(again.status === 200 && again2.data.freeCallsLeft === 2, "off and on again in the same call is free");

  // Noah can't send speech: he didn't share his voice.
  check((await call(noah, "POST", `/calls/${live.id}/speech`, { audio: wav(1, "hello") })).status === 403, "you can't send speech without sharing your voice");
  // Bad audio.
  check((await call(demo, "POST", `/calls/${live.id}/speech`, { audio: Buffer.alloc(400).toString("base64") })).status === 415, "speech that isn't a WAV is refused");
  check((await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(16, "too long") })).status === 413, "a very long piece of speech is refused");

  // Silence makes no subtitle.
  const quiet = await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(1) });
  check(quiet.status === 200 && quiet.data.caption === null, "silence makes no subtitle");

  // Real speech: written out in Spanish, translated to English.
  const said = await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(2, `hola amigo ${tag}`) });
  const c = said.data.caption;
  check(said.status === 200 && c?.text === `hola amigo ${tag}`, "demo's speech is written out");
  check(c?.translated === `[en] hola amigo ${tag}` && c.fromLang === "es" && c.toLang === "en", "and translated into noah's language");
  check(c?.label === "AI translation", "the subtitle is labelled as an AI translation");
  check((await aiCalls()).lastLanguage === "es", "the speaker's language was given to speech-to-text");
  check(!(await db.callCaption.findUnique({ where: { id: c.id } }))?.text.includes("SAY:"), "only the words are kept, not the audio");

  // Both people see it; nobody else does.
  const forNoah = await call(noah, "GET", `/calls/${live.id}/captions`);
  const forDemo = await call(demo, "GET", `/calls/${live.id}/captions`);
  check(forNoah.data.captions?.some((x) => x.id === c.id) && forDemo.data.captions?.some((x) => x.id === c.id), "the listener and the speaker both see the subtitle");
  check((await call(ava, "GET", `/calls/${live.id}/captions`)).status === 404, "someone outside the call can't read the subtitles");

  // The translated AI voice: only the listener, and labelled.
  const voiceCall = await call(noah, "POST", `/captions/${c.id}/audio`);
  check(voiceCall.status === 200 && Buffer.from(voiceCall.data.audio ?? "", "base64").toString().includes(`[en] hola amigo ${tag}`), "noah hears the translation as an AI voice");
  check(voiceCall.data.label === "AI voice · translated from Spanish", "the AI voice is clearly labelled");
  check((await call(demo, "POST", `/captions/${c.id}/audio`)).status === 404, "the speaker can't fetch the listener's AI voice");
  check((await call(ava, "POST", `/captions/${c.id}/audio`)).status === 404, "someone outside can't either");

  // Speech counts against 30 minutes per call.
  const row = await db.callTranslation.findUnique({ where: { callId_userId: { callId: live.id, userId: noah.user.id } } });
  check(row.secondsUsed >= 2.9, "translated seconds are counted for the listener");
  await db.callTranslation.update({ where: { id: row.id }, data: { secondsUsed: 30 * 60 } });
  check((await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(1, "más") })).status === 429, "after 30 minutes in one call, translation stops");
  await db.callTranslation.update({ where: { id: row.id }, data: { secondsUsed: 10 } });

  // The speaker stops sharing: nothing more is sent.
  await call(demo, "PATCH", `/calls/${live.id}`, { shareVoice: false });
  check((await call(demo, "POST", `/calls/${live.id}/speech`, { audio: wav(1, "secreto") })).status === 403, "once the speaker stops sharing, nothing is translated");

  // Free calls run out, then 1 coin.
  const calls = [];
  for (let i = 0; i < 2; i++) {
    const k = await db.call.create({ data: { conversationId: chat.id, callerId: demo.user.id, type: "voice", status: "active", answeredAt: new Date() } });
    calls.push(k);
    await call(noah, "PATCH", `/calls/${k.id}`, { subtitles: true });
  }
  const fourth = await db.call.create({ data: { conversationId: chat.id, callerId: demo.user.id, type: "voice", status: "active", answeredAt: new Date() } });
  const wallet = await db.userWallet.upsert({ where: { userId: noah.user.id }, create: { userId: noah.user.id, balance: 0 }, update: {} });
  await db.userWallet.update({ where: { userId: noah.user.id }, data: { balance: 0 } });
  const broke = await call(noah, "PATCH", `/calls/${fourth.id}`, { subtitles: true });
  check(broke.status === 402, "after 3 free translated calls, with no coins, it asks for a coin");
  await db.userWallet.update({ where: { userId: noah.user.id }, data: { balance: 5 } });
  const paid = await call(noah, "PATCH", `/calls/${fourth.id}`, { subtitles: true });
  check(paid.status === 200 && paid.data.mine.paid === true, "with coins, the 4th translated call turns on");
  check((await db.userWallet.findUnique({ where: { userId: noah.user.id } })).balance === 4, "it cost 1 coin");
  check((await db.ledgerEntry.count({ where: { userId: noah.user.id, kind: "ai_translation" } })) >= 1, "the coin is in the wallet history");
  await db.userWallet.update({ where: { userId: noah.user.id }, data: { balance: wallet.balance } });

  // The call ends: subtitles are deleted.
  await db.call.update({ where: { id: live.id }, data: { status: "ended", endedAt: new Date() } });
  const after = await call(noah, "GET", `/calls/${live.id}/captions`);
  check(after.status === 200 && after.data.captions.length === 0, "subtitles are deleted when the call ends");
  check((await db.callCaption.count({ where: { callId: live.id } })) === 0, "nothing is left in the database");
  check((await call(noah, "PATCH", `/calls/${live.id}`, { subtitles: true })).status === 410, "an ended call can't be changed");
  for (const k of [...calls, fourth]) await db.call.update({ where: { id: k.id }, data: { status: "ended" } });

  // ---------- chat messages ----------
  const text = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, text: `buenos días ${tag}` } });
  check((await call(ava, "POST", `/messages/${text.id}/translate`, { to: "en" })).status === 404, "someone outside the chat can't translate its messages");
  const tr = await call(noah, "POST", `/messages/${text.id}/translate`, { to: "en" });
  check(tr.status === 200 && tr.data.translation?.text === `[en] buenos días ${tag}` && tr.data.translation.label === "AI translation", "noah translates a chat message (labelled AI)");
  check(tr.data.freeMessagesLeft === 2, "it uses one free translation");
  const again3 = await call(noah, "POST", `/messages/${text.id}/translate`, { to: "en" });
  check(again3.data.freeMessagesLeft === 2, "translating the same message again is free");

  // A voice message: written out, then translated.
  const key = `chat/${demo.user.id}/voice-${tag}.wav`;
  await fetch(`${R2}/_test/public/${key}`, { method: "PUT", headers: { "content-type": "audio/wav" }, body: Buffer.from(wav(2, `nos vemos mañana ${tag}`), "base64") });
  const voiceMsg = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, type: "audio", mediaUrl: `${R2_PUBLIC}/${key}` } });
  const vt = await call(noah, "POST", `/messages/${voiceMsg.id}/translate`, { to: "en" });
  check(vt.status === 200 && vt.data.translation?.transcript === `nos vemos mañana ${tag}`, "a voice message is written out");
  check(vt.data.translation?.text === `[en] nos vemos mañana ${tag}`, "and translated");
  const outside = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, type: "audio", mediaUrl: "https://example.com/evil.wav" } });
  check((await call(noah, "POST", `/messages/${outside.id}/translate`, { to: "en" })).status === 422, "voice messages from outside FLIQ's storage aren't fetched");
  const deleted = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, text: "borrado", isDeleted: true } });
  check((await call(noah, "POST", `/messages/${deleted.id}/translate`, { to: "en" })).status === 404, "deleted messages can't be translated");

  // Free message translations run out.
  const m2 = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, text: `uno ${tag}` } });
  const m3 = await db.message.create({ data: { conversationId: chat.id, senderId: demo.user.id, text: `dos ${tag}` } });
  await call(noah, "POST", `/messages/${m2.id}/translate`, { to: "en" });
  await db.userWallet.update({ where: { userId: noah.user.id }, data: { balance: 0 } });
  check((await call(noah, "POST", `/messages/${m3.id}/translate`, { to: "en" })).status === 402, "after 3 free translations, with no coins, it asks for a coin");
  await db.userWallet.update({ where: { userId: noah.user.id }, data: { balance: wallet.balance } });
}

await db.conversation.delete({ where: { id: chat.id } });
await db.$disconnect();
console.log(failed ? `\n${failed} check(s) failed` : "\nAll VOICE BRIDGE checks passed");
process.exit(failed ? 1 : 0);
