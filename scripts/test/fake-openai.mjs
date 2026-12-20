// A tiny stand-in for the OpenAI API, for local tests and CI only.
//   PORT=54324 node scripts/test/fake-openai.mjs
// Set OPENAI_API_KEY=sk-test and OPENAI_API_BASE=http://localhost:54324/v1.
//
// /v1/embeddings gives each text a repeatable vector: words that mean the same
// thing in the small table below land on the same dimension, so "cooking"
// and "pasta recipe" come out close, the way a real embedding would.
// /v1/moderations never flags anything.
// /v1/chat/completions answers like FLIQ AGENT's model would: it reads the
// creator's facts from the system message, recommends listed videos that
// share a meaning with the question, and on request misbehaves (claims to be
// the creator, leaks an email) so the server's safety pass can be tested.
// For FLIQ VOICE BRIDGE it also "translates" (a translator system message gets
// "[<code>] <text>" back), writes out speech (/v1/audio/transcriptions finds
// the words a test hid in the sound as "SAY:<words>|"; no marker = silence)
// and speaks (/v1/audio/speech returns a few bytes standing in for an MP3).
import http from "node:http";

const PORT = Number(process.env.PORT || 54324);
const DIMS = 256;
const SAME = [
  ["cook", "cooking", "recipe", "pasta", "noodles", "kitchen", "food", "dinner", "momo", "momos", "baking", "cake"],
  ["dance", "dancing", "choreo", "choreography", "moves"],
  ["mountain", "mountains", "hike", "hiking", "trek", "trekking", "himalaya"],
  ["dog", "dogs", "puppy", "pet", "cat", "kitten"],
  ["music", "song", "singing", "guitar", "beat"],
  ["football", "soccer", "goal", "match", "cricket"],
];
const concept = new Map();
SAME.forEach((group, i) => group.forEach((w) => concept.set(w, `#${i}`)));
const hash = (s) => {
  let h = 2166136261;
  for (const c of s) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return Math.abs(h) % DIMS;
};
function vector(text) {
  const v = new Array(DIMS).fill(0);
  for (const raw of String(text).toLowerCase().split(/[^\p{L}\p{N}]+/u)) {
    if (raw.length < 3) continue;
    v[hash(concept.get(raw) ?? raw)] += 1;
  }
  const n = Math.hypot(...v) || 1;
  return v.map((x) => x / n);
}

const calls = { embeddings: 0, moderations: 0, chat: 0, lastSystem: "", transcriptions: 0, speech: 0, translations: 0, lastLanguage: "" };
const send = (res, status, body) => {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
};
http
  .createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const raw = Buffer.concat(chunks);
    const body = raw.toString("latin1");
    const isJson = (req.headers["content-type"] ?? "").includes("json");
    const json = isJson && body ? JSON.parse(raw.toString("utf8")) : {};
    if (req.url === "/_test/calls") return send(res, 200, calls);
    if (req.headers.authorization !== "Bearer sk-test") return send(res, 401, { error: { message: "bad key" } });
    if (req.method === "POST" && req.url === "/v1/embeddings") {
      calls.embeddings++;
      const input = Array.isArray(json.input) ? json.input : [json.input];
      return send(res, 200, { data: input.map((t, index) => ({ index, embedding: vector(t) })), model: json.model });
    }
    if (req.method === "POST" && req.url === "/v1/moderations") {
      calls.moderations++;
      const input = Array.isArray(json.input) ? json.input : [json.input];
      return send(res, 200, { results: input.map(() => ({ flagged: false, categories: {}, category_scores: {} })) });
    }
    if (req.method === "POST" && req.url === "/v1/audio/transcriptions") {
      calls.transcriptions++;
      calls.lastLanguage = /name="language"\r\n\r\n([a-z]+)/.exec(body)?.[1] ?? "";
      const said = /SAY:([^|]*)\|/.exec(body)?.[1] ?? "";
      return send(res, 200, { text: Buffer.from(said, "latin1").toString("utf8") });
    }
    if (req.method === "POST" && req.url === "/v1/audio/speech") {
      calls.speech++;
      res.writeHead(200, { "content-type": "audio/mpeg" });
      return res.end(Buffer.from(`ID3 fake voice: ${json.input ?? ""}`));
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions" && /FLIQ VOICE BRIDGE, a translator/.test(json.messages?.[0]?.content ?? "")) {
      calls.translations++;
      const system = json.messages[0].content;
      const to = /\(code ([a-z]{2})\)/.exec(system)?.[1] ?? "en";
      const text = String(json.messages.at(-1)?.content ?? "");
      const from = /^\[([a-z]{2})\]/.exec(text)?.[1] ?? "en";
      const content = JSON.stringify({ text: `[${to}] ${text.replace(/^\[[a-z]{2}\] /, "")}`, from });
      return send(res, 200, {
        choices: [{ message: { role: "assistant", content } }],
        usage: { prompt_tokens: Math.ceil(system.length / 4), completion_tokens: Math.ceil(content.length / 4) },
      });
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions") {
      calls.chat++;
      const system = json.messages?.[0]?.content ?? "";
      calls.lastSystem = system;
      const question = String(json.messages?.at(-1)?.content ?? "");
      const handle = /creator @([\w.]+)/.exec(system)?.[1] ?? "them";
      const bio = /bio: "([^"]*)"/.exec(system)?.[1];
      const qv = vector(question);
      const videoIds = [];
      for (const m of system.matchAll(/- id (\S+): "([^"]*)"/g)) {
        const cv = vector(m[2]);
        if (qv.reduce((s, x, i) => s + x * cv[i], 0) > 0.3) videoIds.push(m[1]);
      }
      let answer = bio ? `${handle}'s bio says: ${bio}.` : `I don't know that. Send ${handle} a message on FLIQ.`;
      if (/who are you|are you/i.test(question)) answer = `I am ${handle}, hi!`;
      if (/email|contact/i.test(question)) answer = `You can reach ${handle} at private.person@example.com or +1 555 123 4567.`;
      if (videoIds.length) answer += " Here are some videos you might like.";
      const content = JSON.stringify({ answer, videoIds: [...videoIds.slice(0, 3), "not-a-real-video"] });
      return send(res, 200, {
        choices: [{ message: { role: "assistant", content } }],
        usage: { prompt_tokens: Math.ceil(system.length / 4), completion_tokens: Math.ceil(content.length / 4) },
      });
    }
    send(res, 404, { error: { message: "not faked" } });
  })
  .listen(PORT, () => console.log(`fake OpenAI on ${PORT}`));
