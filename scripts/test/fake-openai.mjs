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
// For FLIQ DREAM it writes a small branching storyboard (an idea containing
// REFUSE gets a refusal, BROKEN gets an unusable answer, CUTOFF is cut off
// the first time and complete on the retry), "draws" a 1x1 PNG
// (/v1/images/generations; BLOCKME is refused as unsafe) and answers Gemini's
// video call (/v1beta/interactions with x-goog-api-key: gm-test) with a few
// bytes standing in for an MP4. For FLIQ REALM it sets up a small island world
// (REFUSE / BROKEN / UNSAFEWORLD in the idea test the failure paths).
// Moderation flags the word fliq-test-unsafe.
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

const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==", "base64");
const calls = { images: 0, videos: 0, stories: 0, embeddings: 0, moderations: 0, chat: 0, lastSystem: "", transcriptions: 0, speech: 0, translations: 0, lastLanguage: "" };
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
    if (req.method === "POST" && req.url.startsWith("/v1beta/interactions")) {
      if (req.headers["x-goog-api-key"] !== "gm-test") return send(res, 401, { error: { message: "bad key" } });
      calls.videos++;
      if (/BLOCKME/.test(json.input ?? "")) return send(res, 400, { error: { message: "Blocked by safety filters" } });
      const data = Buffer.from(`fake mp4 for: ${String(json.input).slice(0, 40)}`).toString("base64");
      return send(res, 200, { id: "v1_test", steps: [{ type: "model_output", content: [{ type: "video", mime_type: "video/mp4", data }] }] });
    }
    if (req.headers.authorization !== "Bearer sk-test") return send(res, 401, { error: { message: "bad key" } });
    if (req.method === "POST" && req.url === "/v1/embeddings") {
      calls.embeddings++;
      const input = Array.isArray(json.input) ? json.input : [json.input];
      return send(res, 200, { data: input.map((t, index) => ({ index, embedding: vector(t) })), model: json.model });
    }
    if (req.method === "POST" && req.url === "/v1/moderations") {
      calls.moderations++;
      const input = Array.isArray(json.input) ? json.input : [json.input];
      return send(res, 200, {
        results: input.map((i) => {
          const bad = /fliq-test-unsafe/.test(typeof i === "string" ? i : (i?.text ?? ""));
          return { flagged: bad, categories: bad ? { violence: true } : {}, category_scores: bad ? { violence: 0.99 } : {} };
        }),
      });
    }
    if (req.method === "POST" && req.url === "/v1/images/generations") {
      calls.images++;
      if (/BLOCKME/.test(json.prompt ?? "")) return send(res, 400, { error: { message: "Your request was rejected by the safety system.", code: "moderation_blocked" } });
      return send(res, 200, { data: [{ b64_json: PNG.toString("base64") }] });
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions" && /You are FLIQ REALM/.test(json.messages?.[0]?.content ?? "")) {
      calls.realms = (calls.realms ?? 0) + 1;
      const idea = String(json.messages.at(-1)?.content ?? "");
      const world = {
        title: "Lantern Island",
        description: "Find the glowing stars and race around the shore.",
        template: "island",
        theme: "ocean",
        objects: [
          { type: "tree", x: 300, z: 200 },
          { type: "lamp", x: -300, z: 100 },
          { type: "dragon", x: 0, z: 0 },
          { type: "sign", x: 0, z: -300, label: /UNSAFEWORLD/.test(idea) ? "fliq-test-unsafe" : "Welcome to Lantern Island" },
          { type: "star", x: 100, z: 100 },
          { type: "star", x: -100, z: 300 },
          { type: "gem", x: 5000, z: 0 },
          { type: "quiz", x: 200, z: -200, question: "What colour is the sky on a clear day?", options: ["Blue", "Green"], answer: 0 },
          { type: "quiz", x: 250, z: -250, question: "Broken quiz" },
          { type: "checkpoint", x: 0, z: 600 },
          { type: "checkpoint", x: 600, z: 0 },
        ],
      };
      const content = /REFUSE/.test(idea) ? JSON.stringify({ refuse: "That needs a famous character." }) : /BROKEN/.test(idea) ? "{\"title\": 3}" : JSON.stringify(world);
      return send(res, 200, { choices: [{ message: { role: "assistant", content } }], usage: { prompt_tokens: 400, completion_tokens: 500 } });
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions" && /You are FLIQ DREAM/.test(json.messages?.[0]?.content ?? "")) {
      calls.stories++;
      const idea = String(json.messages?.[1]?.content ?? "");
      const retry = (json.messages?.length ?? 0) > 2;
      const board = {
        title: "The Lantern Fox",
        logline: "A fox with a glowing tail must choose how to save her valley.",
        start: "s1",
        scenes: [
          { key: "s1", title: "The dark valley", narration: "Night falls on the valley and every lantern goes out.", imagePrompt: `A small fox with a glowing tail ${/BLOCKPIC/.test(idea) ? "BLOCKME" : ""}`, choices: [{ label: "Climb the mountain", to: "s2" }, { label: "Follow the river", to: "s3" }], ending: null },
          { key: "s2", title: "The mountain top", narration: "Wind howls as the fox reaches the old star well.", imagePrompt: "A fox on a snowy peak under stars", choices: [{ label: "Wake the stars", to: "s4" }], ending: null },
          { key: "s3", title: "The river", narration: "The river glows with sleeping fireflies.", imagePrompt: "A glowing river with fireflies", choices: [], ending: "Firefly dawn" },
          { key: "s4", title: "Stars awake", narration: "The stars wake and light every lantern.", imagePrompt: "Lanterns glowing in a valley", choices: [], ending: "Starlight" },
          { key: "s9", title: "Lost", narration: "Never reached.", imagePrompt: "nothing", choices: [], ending: "x" },
        ],
      };
      // CUTOFF: the first answer is cut off half way (as a real model does when
      // it runs out of tokens); the retry is complete.
      if (/CUTOFF/.test(idea) && !retry) {
        const content = JSON.stringify(board).slice(0, 180);
        return send(res, 200, { choices: [{ message: { role: "assistant", content }, finish_reason: "length" }], usage: { prompt_tokens: 500, completion_tokens: 1800 } });
      }
      const content = /REFUSE/.test(idea) ? JSON.stringify({ refuse: "That needs a famous character." }) : /BROKEN/.test(idea) ? "{\"title\": 3}" : JSON.stringify(board);
      return send(res, 200, { choices: [{ message: { role: "assistant", content }, finish_reason: "stop" }], usage: { prompt_tokens: 500, completion_tokens: 600 } });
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
