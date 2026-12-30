// A tiny stand-in for Google's token endpoint and Firebase Cloud Messaging,
// for local tests and CI only.
//   PORT=54323 node scripts/test/fake-fcm.mjs
// `node scripts/test/fake-fcm.mjs --account` prints a throwaway service-account
// key file (fresh RSA key) pointing at the fake, for FIREBASE_SERVICE_ACCOUNT;
// also set FCM_API_BASE=http://localhost:54323.
import http from "node:http";
import { generateKeyPairSync } from "node:crypto";

const PORT = Number(process.env.PORT || 54323);

if (process.argv.includes("--account")) {
  const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  console.log(
    JSON.stringify({
      type: "service_account",
      project_id: "fliq-test",
      client_email: "push@fliq-test.iam.gserviceaccount.com",
      private_key: privateKey.export({ type: "pkcs8", format: "pem" }),
      token_uri: `http://localhost:${PORT}/token`,
    })
  );
  process.exit(0);
}

const sent = [];
const send = (res, status, body) => {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
};
async function read(req) {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  return Buffer.concat(chunks).toString("utf8");
}

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, `http://localhost:${PORT}`);
    const body = await read(req);
    if (req.method === "POST" && url.pathname === "/token") {
      const form = new URLSearchParams(body);
      const parts = (form.get("assertion") || "").split(".");
      if (form.get("grant_type") !== "urn:ietf:params:oauth:grant-type:jwt-bearer" || parts.length !== 3) {
        return send(res, 400, { error: "invalid_grant", error_description: "bad assertion" });
      }
      return send(res, 200, { access_token: "fcm-test-token", expires_in: 3600, token_type: "Bearer" });
    }
    const m = url.pathname.match(/^\/v1\/projects\/([^/]+)\/messages:send$/);
    if (req.method === "POST" && m) {
      if (req.headers.authorization !== "Bearer fcm-test-token") return send(res, 401, { error: { status: "UNAUTHENTICATED" } });
      const { message } = JSON.parse(body);
      if (String(message.token).startsWith("gone-")) {
        return send(res, 404, { error: { status: "NOT_FOUND", details: [{ errorCode: "UNREGISTERED" }] } });
      }
      sent.push({ project: m[1], ...message });
      return send(res, 200, { name: `projects/${m[1]}/messages/${sent.length}` });
    }
    if (req.method === "GET" && url.pathname === "/_test/sent") return send(res, 200, { sent });
    send(res, 404, { error: "not found" });
  })
  .listen(PORT, () => console.log(`fake FCM on :${PORT}`));
