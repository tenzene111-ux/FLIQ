// A tiny stand-in for the OpenAI API, for local tests and CI only.
//   PORT=54324 node scripts/test/fake-openai.mjs
// Set OPENAI_API_KEY=sk-test and OPENAI_API_BASE=http://localhost:54324/v1.
//
// /v1/embeddings gives each text a repeatable vector: words that mean the same
// thing in the small table below land on the same dimension, so "cooking"
// and "pasta recipe" come out close, the way a real embedding would.
// /v1/moderations never flags anything.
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

const calls = { embeddings: 0, moderations: 0 };
const send = (res, status, body) => {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
};
http
  .createServer(async (req, res) => {
    let body = "";
    for await (const chunk of req) body += chunk;
    const json = body ? JSON.parse(body) : {};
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
    send(res, 404, { error: { message: "not faked" } });
  })
  .listen(PORT, () => console.log(`fake OpenAI on ${PORT}`));
