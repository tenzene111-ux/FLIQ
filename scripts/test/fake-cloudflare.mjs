// A tiny stand-in for Cloudflare Stream (direct uploads) and R2 (signed PUTs),
// for local tests and CI only.
//   PORT=54322 node scripts/test/fake-cloudflare.mjs
// Then: CLOUDFLARE_API_BASE=http://localhost:54322/client/v4 CLOUDFLARE_ACCOUNT_ID=acct
//       CLOUDFLARE_STREAM_TOKEN=cf-test R2_ENDPOINT=http://localhost:54322/r2 R2_BUCKET=fliq
//       R2_ACCESS_KEY_ID=r2key R2_SECRET_ACCESS_KEY=r2secret R2_PUBLIC_URL=http://localhost:54322/public
import http from "node:http";
import { randomBytes } from "node:crypto";

const PORT = Number(process.env.PORT || 54322);
const BASE = `http://localhost:${PORT}`;
const videos = new Map(); // uid -> { uid, creator, meta, uploaded, ready }
const objects = new Map(); // key -> { type, size }
const files = new Map(); // key -> { type, body }, served at /public/<key>

const send = (res, status, body) => {
  res.writeHead(status, { "content-type": "application/json", "access-control-allow-origin": "*" });
  res.end(JSON.stringify(body));
};
const ok = (res, result) => send(res, 200, { success: true, errors: [], result });
async function read(req) {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  return Buffer.concat(chunks);
}
const view = (v) => ({
  uid: v.uid,
  creator: v.creator,
  meta: v.meta,
  readyToStream: v.ready,
  status: { state: v.ready ? "ready" : v.uploaded ? "inprogress" : "pendingupload" },
  playback: { hls: `${BASE}/stream/${v.uid}/manifest/video.m3u8`, dash: `${BASE}/stream/${v.uid}/manifest/video.mpd` },
  thumbnail: `${BASE}/stream/${v.uid}/thumbnails/thumbnail.jpg`,
  duration: v.ready ? 12.4 : -1,
});

let webhook = null; // the "video is ready" address the site registered

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, BASE);
    const p = url.pathname;
    const api = p.match(/^\/client\/v4\/accounts\/[^/]+\/stream(\/.*)?$/);
    if (api) {
      if (req.headers.authorization !== "Bearer cf-test") return send(res, 401, { success: false, errors: [{ message: "auth" }] });
      const rest = api[1] || "";
      if (req.method === "POST" && rest === "/direct_upload") {
        const body = JSON.parse((await read(req)).toString() || "{}");
        if (!body.maxDurationSeconds) return send(res, 400, { success: false, errors: [{ message: "maxDurationSeconds required" }] });
        const uid = randomBytes(16).toString("hex");
        videos.set(uid, { uid, creator: body.creator ?? null, meta: body.meta ?? {}, uploaded: false, ready: false });
        return ok(res, { uid, uploadURL: `${BASE}/upload/${uid}` });
      }
      if (req.method === "GET" && rest === "") return ok(res, [...videos.values()].slice(0, 1).map(view));
      if (req.method === "PUT" && rest === "/webhook") {
        const body = JSON.parse((await read(req)).toString() || "{}");
        if (!/^https?:\/\//.test(body.notificationUrl || "")) return send(res, 400, { success: false, errors: [{ message: "notificationUrl" }] });
        webhook = body.notificationUrl;
        return ok(res, { notificationUrl: webhook, secret: "whsec-test", modified: new Date().toISOString() });
      }
      const m = rest.match(/^\/([a-f0-9]{32})(\/downloads)?$/);
      const v = m && videos.get(m[1]);
      if (!v) return send(res, 404, { success: false, errors: [{ message: "not found" }] });
      if (m[2] && req.method === "POST") return ok(res, { default: { status: "inprogress", url: `${BASE}/stream/${v.uid}/downloads/default.mp4` } });
      return ok(res, view(v));
    }
    if (req.method === "POST" && p.startsWith("/upload/")) {
      const v = videos.get(p.split("/")[2]);
      const body = await read(req);
      if (!v || v.uploaded || !String(req.headers["content-type"]).startsWith("multipart/form-data") || body.length === 0)
        return send(res, 400, { success: false });
      v.uploaded = true;
      return send(res, 200, { success: true });
    }
    if (req.method === "PUT" && p.startsWith("/r2/")) {
      const q = url.searchParams;
      const signed = (q.get("X-Amz-SignedHeaders") || "").split(";");
      // A signed URL (phone uploads) or a signed Authorization header
      // (server uploads, such as FLIQ DREAM pictures).
      const auth = String(req.headers.authorization || "");
      const urlSigned = q.get("X-Amz-Signature") && q.get("X-Amz-Credential")?.startsWith("r2key/") && signed.includes("content-type");
      const headerSigned = auth.startsWith("AWS4-HMAC-SHA256 Credential=r2key/") && auth.includes("Signature=");
      if (!urlSigned && !headerSigned) return send(res, 403, { error: "SignatureDoesNotMatch" });
      const [, , bucket, ...key] = p.split("/");
      if (bucket !== "fliq") return send(res, 404, { error: "NoSuchBucket" });
      // Like R2, refuse a body that comes without its length.
      if (!req.headers["content-length"]) return send(res, 411, { error: "MissingContentLength" });
      const body = await read(req);
      objects.set(key.join("/"), { type: req.headers["content-type"], size: body.length });
      files.set(key.join("/"), { type: req.headers["content-type"], body });
      res.writeHead(200, { etag: '"x"' });
      return res.end();
    }
    if ((req.method === "GET" || req.method === "DELETE") && p.startsWith("/r2/fliq/")) {
      const auth = String(req.headers.authorization || "");
      if (!auth.startsWith("AWS4-HMAC-SHA256 Credential=r2key/")) return send(res, 403, { error: "SignatureDoesNotMatch" });
      const key = p.slice("/r2/fliq/".length);
      if (req.method === "DELETE") {
        objects.delete(key);
        files.delete(key);
        res.writeHead(204);
        return res.end();
      }
      const f = files.get(key);
      if (!f) return send(res, 404, { error: "NoSuchKey" });
      res.writeHead(200, { "content-type": f.type || "application/octet-stream" });
      return res.end(f.body);
    }
    if (p === "/_test/webhook") return send(res, 200, { url: webhook });
    if (p.startsWith("/_test/ready/")) {
      const v = videos.get(p.split("/")[3]);
      if (v) v.ready = true;
      return send(res, v ? 200 : 404, { ok: Boolean(v) });
    }
    if (p === "/_test/objects") return send(res, 200, Object.fromEntries(objects));
    // Tests can put a file straight into the bucket, and read files back at
    // R2_PUBLIC_URL (http://localhost:54322/public/<key>).
    if (req.method === "PUT" && p.startsWith("/_test/public/")) {
      const body = await read(req);
      files.set(p.slice("/_test/public/".length), { type: req.headers["content-type"], body });
      return send(res, 200, { ok: true });
    }
    if (req.method === "GET" && p.startsWith("/public/")) {
      const f = files.get(p.slice("/public/".length));
      if (!f) return send(res, 404, { error: "NoSuchKey" });
      res.writeHead(200, { "content-type": f.type || "application/octet-stream" });
      return res.end(f.body);
    }
    send(res, 404, { error: "not found" });
  })
  .listen(PORT, () => console.log(`Fake Cloudflare on ${BASE}`));
