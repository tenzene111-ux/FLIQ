import { getStripe } from "@/lib/stripe";
import { sendEmail } from "@/lib/mailer";

/**
 * Every outside service Fliq can use, what it unlocks, which settings
 * (Vercel environment variables) it needs, and a live check that the keys
 * actually work. Powers Admin → Services. Only reports whether a setting is
 * present — values are never sent to the browser.
 */
export type ServiceId = "redis" | "agora" | "cloudflare" | "stripe" | "email" | "google" | "apple" | "captions" | "storage" | "r2" | "push";

export type ServiceDef = {
  id: ServiceId;
  name: string;
  unlocks: string;
  required: string[];
  optional?: string[];
  /** Exact value a setting must have, e.g. STORAGE_PROVIDER=vercel-blob */
  expect?: Record<string, string>;
  setupUrl: string;
  steps: string[];
  cost: string;
};

export const SERVICES: ServiceDef[] = [
  {
    id: "storage",
    name: "Video & photo storage (Vercel Blob)",
    unlocks: "Uploads that survive redeploys. Without it, new uploads disappear on Vercel.",
    required: ["STORAGE_PROVIDER", "BLOB_READ_WRITE_TOKEN"],
    expect: { STORAGE_PROVIDER: "vercel-blob" },
    setupUrl: "https://vercel.com/dashboard/stores",
    steps: [
      "Vercel → your project → Storage → Create → Blob, and connect it to the project (adds BLOB_READ_WRITE_TOKEN).",
      "Add STORAGE_PROVIDER = vercel-blob.",
    ],
    cost: "Free tier, then pay per GB.",
  },
  {
    id: "redis",
    name: "Shared live state (Upstash Redis)",
    unlocks: "LIVE chat, online status, typing indicators and spam limits that work across all servers as traffic grows.",
    required: ["KV_REST_API_URL", "KV_REST_API_TOKEN"],
    setupUrl: "https://vercel.com/marketplace/upstash",
    steps: [
      "Vercel → your project → Storage → Create → Upstash for Redis (free tier), pick the region closest to your database, and connect it to the project. It adds KV_REST_API_URL and KV_REST_API_TOKEN automatically.",
    ],
    cost: "Free up to 500,000 commands/month, then pay as you go.",
  },
  {
    id: "agora",
    name: "Live rooms in the phone app (Agora)",
    unlocks: "Going LIVE and watching from the phone apps, guests on stage, audio rooms and PK battles.",
    required: ["AGORA_APP_ID", "AGORA_APP_CERTIFICATE"],
    setupUrl: "https://console.agora.io/",
    steps: [
      "Sign up at console.agora.io and create a project with \"Secured mode: App ID + Token\".",
      "Copy the project's App ID into AGORA_APP_ID and its Primary Certificate into AGORA_APP_CERTIFICATE.",
      "Ask Agora support to turn on \"co-host authentication\" for the project (so only the host and guests on stage can send video) and \"cross-channel media relay\" (needed for PK battles).",
      "Put the same App ID in the phone app build (see mobile/README.md).",
    ],
    cost: "10,000 free minutes a month, then about $1.99 per 1,000 viewer-minutes (HD video) or $0.59 (audio).",
  },
  {
    id: "cloudflare",
    name: "Smooth streaming & live video (Cloudflare Stream)",
    unlocks: "Fast adaptive video playback and real live video for LIVE viewers.",
    required: ["CLOUDFLARE_ACCOUNT_ID", "CLOUDFLARE_STREAM_TOKEN", "NEXT_PUBLIC_APP_URL"],
    optional: ["CLOUDFLARE_STREAM_WEBHOOK_SECRET"],
    setupUrl: "https://dash.cloudflare.com/?to=/:account/stream",
    steps: [
      "Cloudflare dashboard → Stream → subscribe.",
      "Copy your Account ID into CLOUDFLARE_ACCOUNT_ID.",
      "My Profile → API Tokens → Create token with the \"Stream: Edit\" permission → CLOUDFLARE_STREAM_TOKEN.",
      "NEXT_PUBLIC_APP_URL = your site address, e.g. https://fliqapp.app",
    ],
    cost: "From $5/month (1,000 stored minutes) + $1 per 1,000 minutes watched.",
  },
  {
    id: "push",
    name: "Push notifications (Firebase)",
    unlocks: "Phones get a notification for new messages, likes, comments, followers and LIVEs, even when the app is closed.",
    required: ["FIREBASE_SERVICE_ACCOUNT", "NEXT_PUBLIC_APP_URL"],
    setupUrl: "https://console.firebase.google.com",
    steps: [
      "Firebase console → Create a project (Analytics off) → add the Android app com.fliq.fliq_mobile (and iOS com.fliq.fliqMobile).",
      "Project settings → Service accounts → Generate new private key → paste the whole file into FIREBASE_SERVICE_ACCOUNT.",
      "Press \"Check it works\": it connects the database to this site so pushes go out (see docs/push-notifications.md).",
    ],
    cost: "Free.",
  },
  {
    id: "r2",
    name: "Direct photo uploads (Cloudflare R2)",
    unlocks: "Photos go straight from the phone or browser to Cloudflare, with no size limit from the website. Videos go straight to Cloudflare Stream once Stream is set up.",
    required: ["R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY", "R2_BUCKET", "R2_PUBLIC_URL"],
    optional: ["R2_ACCOUNT_ID"],
    setupUrl: "https://dash.cloudflare.com/?to=/:account/r2/overview",
    steps: [
      "Cloudflare dashboard → R2 → Create bucket (e.g. fliq-media, location Asia-Pacific) → R2_BUCKET.",
      "Bucket → Settings → Public access → allow the r2.dev address (or connect a domain) → R2_PUBLIC_URL.",
      "Bucket → Settings → CORS policy → allow PUT with header Content-Type from your site (see docs/direct-uploads.md).",
      "R2 → Manage API tokens → Create (Object Read & Write, this bucket) → R2_ACCESS_KEY_ID and R2_SECRET_ACCESS_KEY.",
      "Uses CLOUDFLARE_ACCOUNT_ID (or R2_ACCOUNT_ID). Optional: STORAGE_PROVIDER = r2 to keep avatars there too.",
    ],
    cost: "10 GB free, then $0.015 per GB a month; no fee for people viewing.",
  },
  {
    id: "stripe",
    name: "Coin purchases & payouts (Stripe)",
    unlocks: "Buying coins, creator cash-outs, and paid video promotion.",
    required: ["STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET"],
    setupUrl: "https://dashboard.stripe.com/apikeys",
    steps: [
      "FLIQ's money is in ngultrum (Nu.), which Stripe can't charge or pay out. Even with these keys, coins and cash-outs stay closed until a Bhutanese payment service is connected.",
      "Stripe dashboard → Developers → API keys → copy the Secret key → STRIPE_SECRET_KEY (start with a test key, sk_test_...).",
      "Developers → Webhooks → Add endpoint: <your site>/api/webhooks/stripe, events checkout.session.completed, checkout.session.async_payment_succeeded, checkout.session.expired, checkout.session.async_payment_failed → copy the Signing secret → STRIPE_WEBHOOK_SECRET.",
      "For creator payouts: Stripe dashboard → Connect → get started (choose Express accounts). Payouts are paid from your Stripe balance, so coin sales fund them.",
    ],
    cost: "No monthly fee; 2.9% + 30¢ per card payment (US).",
  },
  {
    id: "email",
    name: "Email (Resend)",
    unlocks: "Password reset and email verification emails.",
    required: ["EMAIL_PROVIDER", "RESEND_API_KEY", "EMAIL_FROM"],
    expect: { EMAIL_PROVIDER: "resend" },
    setupUrl: "https://resend.com/api-keys",
    steps: [
      "resend.com → Domains → add and verify your domain.",
      "API Keys → create one → RESEND_API_KEY.",
      "EMAIL_PROVIDER = resend, EMAIL_FROM = Fliq <noreply@yourdomain.com>.",
    ],
    cost: "Free up to 3,000 emails/month.",
  },
  {
    id: "google",
    name: "Sign in with Google",
    unlocks: "The \"Continue with Google\" button.",
    required: ["GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET"],
    setupUrl: "https://console.cloud.google.com/apis/credentials",
    steps: [
      "Google Cloud Console → APIs & Services → OAuth consent screen: set it up (External).",
      "Credentials → Create credentials → OAuth client ID → Web application.",
      "Authorized redirect URI: <your site>/api/auth/google/callback",
      "Copy the Client ID and Client secret into GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET.",
    ],
    cost: "Free.",
  },
  {
    id: "apple",
    name: "Sign in with Apple",
    unlocks: "The \"Continue with Apple\" button.",
    required: ["APPLE_CLIENT_ID", "APPLE_TEAM_ID", "APPLE_KEY_ID", "APPLE_PRIVATE_KEY"],
    setupUrl: "https://developer.apple.com/account/resources/identifiers/list/serviceId",
    steps: [
      "Needs an Apple Developer Program membership.",
      "Certificates, IDs & Profiles → Identifiers → add a Services ID with Sign in with Apple; return URL <your site>/api/auth/apple/callback → APPLE_CLIENT_ID.",
      "Keys → create a key with Sign in with Apple → APPLE_KEY_ID, and paste the .p8 file contents into APPLE_PRIVATE_KEY.",
      "Your Team ID (top right of the developer site) → APPLE_TEAM_ID.",
    ],
    cost: "$99/year Apple Developer membership.",
  },
  {
    id: "captions",
    name: "Auto-captions & safety checks (OpenAI)",
    unlocks: "Real subtitles from the Captions toggle, and automatic detection of harmful posts, comments, chat and DMs (the moderation check itself is free).",
    required: ["OPENAI_API_KEY"],
    setupUrl: "https://platform.openai.com/api-keys",
    steps: ["platform.openai.com → API keys → Create → OPENAI_API_KEY (add a few dollars of credit)."],
    cost: "About $0.006 per minute of video.",
  },
];

export type ServiceStatus = { id: ServiceId; state: "ready" | "partial" | "off"; missing: string[]; wrong: string[] };

// Settings that have an alternative name (the Upstash integration uses either).
const ALIASES: Record<string, string> = { KV_REST_API_URL: "UPSTASH_REDIS_REST_URL", KV_REST_API_TOKEN: "UPSTASH_REDIS_REST_TOKEN" };

export function serviceStatus(def: ServiceDef): ServiceStatus {
  const missing = def.required.filter((k) => !process.env[k]?.trim() && !(ALIASES[k] && process.env[ALIASES[k]]?.trim()));
  const wrong = Object.entries(def.expect ?? {})
    .filter(([k, v]) => process.env[k] && process.env[k] !== v)
    .map(([k, v]) => `${k} should be "${v}"`);
  const state = missing.length === 0 && wrong.length === 0 ? "ready" : missing.length === def.required.length ? "off" : "partial";
  return { id: def.id, state, missing, wrong };
}

/** Makes one cheap real call with the configured keys. Returns a plain-language result. */
export async function testService(id: ServiceId, adminEmail: string): Promise<{ ok: boolean; message: string }> {
  try {
    switch (id) {
      case "cloudflare": {
        const res = await fetch(`${(process.env.CLOUDFLARE_API_BASE || "https://api.cloudflare.com/client/v4").replace(/\/+$/, "")}/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/stream?limit=1`, {
          headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_STREAM_TOKEN}` },
        });
        if (!res.ok) return { ok: false, message: `Cloudflare rejected the keys (${res.status}). Check the Account ID and that the token has Stream: Edit.` };
        // Also connect the "video is ready" webhook and finish any posts stuck on "processing".
        const { connectStreamWebhook, finishPendingUploads } = await import("@/lib/video-stream");
        const hook = await connectStreamWebhook().then(() => "The \"video is ready\" webhook is connected.").catch(
          (err) => `Couldn't connect the webhook (${err instanceof Error ? err.message : err}).`,
        );
        const done = await finishPendingUploads();
        const parts = [`Cloudflare accepted the keys. ${hook}`];
        if (done.published) parts.push(`${done.published} waiting video${done.published === 1 ? "" : "s"} went live.`);
        if (done.waiting) parts.push(`${done.waiting} still being prepared by Cloudflare; check again in a minute.`);
        if (done.failed) parts.push(`${done.failed} couldn't be processed by Cloudflare (marked failed).`);
        return { ok: true, message: parts.join(" ") };
      }
      case "stripe": {
        const account = await getStripe().balance.retrieve();
        return { ok: true, message: `Stripe accepted the key (${account.livemode ? "live" : "test"} mode).` };
      }
      case "email": {
        await sendEmail({ to: adminEmail, subject: "Fliq test email", html: "<p>Email is working. 🎉</p>" });
        return { ok: true, message: `Test email sent to ${adminEmail}.` };
      }
      case "captions": {
        const res = await fetch("https://api.openai.com/v1/models", { headers: { Authorization: `Bearer ${process.env.OPENAI_API_KEY}` } });
        return res.ok ? { ok: true, message: "OpenAI accepted the key." } : { ok: false, message: `OpenAI rejected the key (${res.status}).` };
      }
      case "push": {
        const { fcmAccessToken, connectPushHook } = await import("@/lib/push");
        await fcmAccessToken();
        const hook = await connectPushHook();
        return hook.databaseCanCall
          ? { ok: true, message: "Firebase accepted the key, and the database will send pushes through this site." }
          : { ok: false, message: "Firebase accepted the key, but the database can't make web calls (pg_net is missing), so no pushes go out yet." };
      }
      case "r2": {
        const { putToR2 } = await import("@/lib/r2");
        const { url } = await putToR2(Buffer.from("ok"), { folder: "health", ext: "txt", contentType: "text/plain" });
        return { ok: true, message: `R2 accepted an upload (${url}).` };
      }
      case "storage": {
        const { list } = await import("@vercel/blob");
        await list({ limit: 1 });
        return { ok: true, message: "Vercel Blob is reachable." };
      }
      case "redis": {
        const { kv } = await import("@/lib/kv");
        await kv().set("health:ping", "1", { px: 60_000 });
        return { ok: true, message: "Redis is reachable." };
      }
      case "agora": {
        const { buildRoomPass } = await import("@/lib/agora");
        const pass = buildRoomPass("health-check", "admin", "subscriber");
        return pass.token
          ? { ok: true, message: "Room passes can be made. Go live from the phone app to finish checking." }
          : { ok: false, message: "Couldn't make a room pass. Check the App ID and certificate." };
      }
      case "google":
      case "apple":
        return { ok: true, message: "Settings are present. Try the sign-in button on the login page to finish checking." };
    }
  } catch (err) {
    return { ok: false, message: err instanceof Error ? err.message.slice(0, 300) : "The check failed." };
  }
}
