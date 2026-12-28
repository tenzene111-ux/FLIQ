// A tiny stand-in for Supabase Auth, for local tests and CI only. It speaks
// the handful of endpoints src/lib/supabase-auth.ts uses (admin users, sign-in
// links, password sign-in, signing keys) and checks bcrypt hashes the way Supabase does.
//   PORT=54321 node scripts/test/fake-supabase-auth.mjs
// Then: SUPABASE_URL=http://localhost:54321 SUPABASE_PUBLISHABLE_KEY=sb_publishable_test
//       SUPABASE_SECRET_KEY=sb_secret_test
import http from "node:http";
import bcrypt from "bcryptjs";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

const PORT = Number(process.env.PORT || 54321);
const BASE = `http://localhost:${PORT}`;
const PUBLISHABLE = "sb_publishable_test";
const SECRET = "sb_secret_test";
const { publicKey, privateKey } = await generateKeyPair("ES256");
const KID = `test-${Date.now()}`;
const jwk = { ...(await exportJWK(publicKey)), kid: KID, alg: "ES256", use: "sig" };
const users = new Map(); // id -> { id, email, password_hash, app_metadata }
const refreshTokens = new Map(); // refresh token -> user id
const linkTokens = new Map(); // one-time sign-in link hash -> user id

function send(res, status, body) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
}
async function readBody(req) {
  let raw = "";
  for await (const chunk of req) raw += chunk;
  return raw ? JSON.parse(raw) : {};
}

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, BASE);
    const key = req.headers.apikey;
    if (url.pathname === "/auth/v1/.well-known/jwks.json") return send(res, 200, { keys: [jwk] });

    if (url.pathname.startsWith("/auth/v1/admin/")) {
      if (key !== SECRET || req.headers.authorization) return send(res, 401, { msg: "Invalid API key" });
      if (req.method === "POST" && url.pathname === "/auth/v1/admin/generate_link") {
        const body = await readBody(req);
        const user = [...users.values()].find((u) => u.email === body.email);
        if (body.type !== "magiclink" || !user) return send(res, 422, { msg: "User not found" });
        const hash = `h-${crypto.randomUUID()}`;
        linkTokens.set(hash, user.id);
        return send(res, 200, { id: user.id, email: user.email, hashed_token: hash, verification_type: "magiclink" });
      }
      const id = url.pathname.split("/")[5];
      if (req.method === "POST" && url.pathname === "/auth/v1/admin/users") {
        const body = await readBody(req);
        if (users.has(body.id)) return send(res, 422, { error_code: "user_already_exists", msg: "User already exists" });
        if ([...users.values()].some((u) => u.email === body.email))
          return send(res, 422, { error_code: "email_exists", msg: "A user with this email address has already been registered" });
        const user = { id: body.id || crypto.randomUUID(), email: body.email, password_hash: body.password_hash ?? null, app_metadata: body.app_metadata ?? {} };
        users.set(user.id, user);
        return send(res, 200, { id: user.id, email: user.email, app_metadata: user.app_metadata });
      }
      const user = users.get(id);
      if (!user) return send(res, 404, { error_code: "user_not_found", msg: "User not found" });
      if (req.method === "GET") return send(res, 200, { id: user.id, email: user.email, app_metadata: user.app_metadata });
      if (req.method === "PUT") {
        const body = await readBody(req);
        if (body.password_hash) user.password_hash = body.password_hash;
        if (body.password) user.password_hash = await bcrypt.hash(body.password, 4);
        return send(res, 200, { id: user.id, email: user.email });
      }
    }

    const isVerify = req.method === "POST" && url.pathname === "/auth/v1/verify";
    if ((req.method === "POST" && url.pathname === "/auth/v1/token") || isVerify) {
      if (key !== PUBLISHABLE) return send(res, 401, { msg: "Invalid API key" });
      const grant = isVerify ? "link" : url.searchParams.get("grant_type");
      const body = await readBody(req);
      let user;
      if (grant === "link") {
        const id = linkTokens.get(body.token_hash);
        linkTokens.delete(body.token_hash); // single use
        user = body.type === "magiclink" && id && users.get(id);
        if (!user) return send(res, 403, { error_code: "otp_expired", msg: "Email link is invalid or has expired" });
      } else if (grant === "password") {
        user = [...users.values()].find((u) => u.email === body.email);
        if (!user?.password_hash || !(await bcrypt.compare(body.password, user.password_hash)))
          return send(res, 400, { error_code: "invalid_credentials", msg: "Invalid login credentials" });
      } else if (grant === "refresh_token") {
        const id = refreshTokens.get(body.refresh_token);
        refreshTokens.delete(body.refresh_token); // single use, like Supabase
        user = id && users.get(id);
        if (!user) return send(res, 400, { error_code: "refresh_token_not_found", msg: "Invalid Refresh Token" });
      } else return send(res, 400, { msg: "unsupported grant" });
      const email = user.email;
      const refresh = `r-${crypto.randomUUID()}`;
      refreshTokens.set(refresh, user.id);
      const now = Math.floor(Date.now() / 1000);
      const access = await new SignJWT({ role: "authenticated", email })
        .setProtectedHeader({ alg: "ES256", kid: KID, typ: "JWT" })
        .setIssuer(`${BASE}/auth/v1`)
        .setAudience("authenticated")
        .setSubject(user.id)
        .setIssuedAt(now)
        .setExpirationTime(now + 3600)
        .sign(privateKey);
      return send(res, 200, { access_token: access, refresh_token: refresh, expires_in: 3600, expires_at: now + 3600 });
    }

    if (url.pathname === "/_test/users") return send(res, 200, [...users.values()].map(({ id, email }) => ({ id, email })));
    send(res, 404, { msg: "Not found" });
  })
  .listen(PORT, () => console.log(`Fake Supabase Auth on ${BASE}`));
