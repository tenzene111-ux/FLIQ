import { createSign, randomBytes, timingSafeEqual } from "crypto";
import { prisma } from "@/lib/db";

/**
 * Push notifications through Firebase Cloud Messaging (Phase 5).
 *
 * FIREBASE_SERVICE_ACCOUNT holds the service-account key file from Firebase
 * (Project settings → Service accounts → Generate new private key), pasted
 * whole (JSON) or base64-encoded. FCM_API_BASE can point at a fake in tests.
 *
 * The database calls POST /api/push/hook when a notification or a message is
 * saved (see the push migration); that route uses `pushForRow` below.
 */

type ServiceAccount = { project_id: string; client_email: string; private_key: string; token_uri?: string };

export function serviceAccount(): ServiceAccount | null {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT?.trim();
  if (!raw) return null;
  try {
    const text = raw.startsWith("{") ? raw : Buffer.from(raw, "base64").toString("utf8");
    const json = JSON.parse(text) as Partial<ServiceAccount>;
    if (!json.project_id || !json.client_email || !json.private_key) return null;
    return { ...json, private_key: json.private_key.replace(/\\n/g, "\n") } as ServiceAccount;
  } catch {
    return null;
  }
}

export function isPushEnabled() {
  return serviceAccount() !== null;
}

let cached: { token: string; expiresAt: number; email: string } | null = null;

function b64url(input: Buffer | string) {
  return Buffer.from(input).toString("base64").replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}

/** A Google OAuth access token for FCM, made from the service-account key. */
export async function fcmAccessToken(): Promise<string> {
  const account = serviceAccount();
  if (!account) throw new Error("FIREBASE_SERVICE_ACCOUNT is not set or isn't a Firebase key file");
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.email === account.client_email && cached.expiresAt - 60 > now) return cached.token;

  const tokenUri = account.token_uri || "https://oauth2.googleapis.com/token";
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(
    JSON.stringify({
      iss: account.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: tokenUri,
      iat: now,
      exp: now + 3600,
    })
  );
  const signer = createSign("RSA-SHA256");
  signer.update(`${header}.${claims}`);
  const assertion = `${header}.${claims}.${b64url(signer.sign(account.private_key))}`;

  const res = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
  });
  const data = (await res.json().catch(() => ({}))) as { access_token?: string; expires_in?: number; error_description?: string };
  if (!res.ok || !data.access_token) throw new Error(`Google refused the Firebase key: ${data.error_description ?? res.status}`);
  cached = { token: data.access_token, expiresAt: now + (data.expires_in ?? 3600), email: account.client_email };
  return data.access_token;
}

export type PushMessage = { title: string; body: string; data?: Record<string, string> };

/** Sends one push. Returns "sent", "gone" (token no longer valid) or "failed". */
export async function sendPush(token: string, message: PushMessage): Promise<"sent" | "gone" | "failed"> {
  const account = serviceAccount();
  if (!account) return "failed";
  const base = (process.env.FCM_API_BASE || "https://fcm.googleapis.com").replace(/\/+$/, "");
  const res = await fetch(`${base}/v1/projects/${account.project_id}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${await fcmAccessToken()}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        token,
        notification: { title: message.title, body: message.body },
        data: message.data ?? {},
        android: { priority: "high", notification: { sound: "default" } },
        apns: { payload: { aps: { sound: "default" } } },
      },
    }),
  });
  if (res.ok) return "sent";
  const err = (await res.json().catch(() => ({}))) as { error?: { status?: string; details?: { errorCode?: string }[] } };
  const code = err.error?.details?.find((d) => d.errorCode)?.errorCode ?? err.error?.status;
  if (res.status === 404 || code === "UNREGISTERED" || code === "INVALID_ARGUMENT") return "gone";
  console.warn(`[push] FCM refused a push (${res.status} ${code ?? ""})`);
  return "failed";
}

/** Pushes to every phone of these people, forgetting phones that are gone. */
export async function pushToUsers(userIds: string[], message: PushMessage) {
  if (!isPushEnabled() || userIds.length === 0) return { sent: 0, gone: 0, failed: 0 };
  const devices = await prisma.pushDevice.findMany({ where: { userId: { in: userIds } }, select: { id: true, token: true } });
  const counts = { sent: 0, gone: 0, failed: 0 };
  await Promise.all(
    devices.map(async (d) => {
      const result = await sendPush(d.token, message).catch(() => "failed" as const);
      counts[result] += 1;
      if (result === "gone") await prisma.pushDevice.delete({ where: { id: d.id } }).catch(() => {});
    })
  );
  return counts;
}

function clip(text: string, max = 120) {
  return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

const NOTIFICATION_TEXT: Record<string, (c: string) => string> = {
  like: () => "liked your video.",
  comment: (c) => `commented: ${c}`,
  follow: () => "started following you.",
  follow_request: () => "wants to follow you.",
  share: () => "shared your video.",
  mention: (c) => `mentioned you: ${c}`,
  video_reply: () => "replied to your comment with a video.",
  live: () => "is live now.",
  live_guest_invite: () => "invited you to co-host their LIVE.",
  capsule: (c) => `opened a time capsule for you: ${c}`,
  capsule_invite: (c) => `sealed a time capsule for you: ${c}. It stays locked until its date.`,
  capsule_collab: (c) => `invited you to add to a time capsule: ${c}`,
  capsule_cancelled: (c) => `cancelled a time capsule: ${c}`,
  dna: (c) => c,
  cocreate: (c) => c,
  proof: (c) => c,
  family: (c) => c,
};

/** Builds and sends the push for a saved notification or message. */
export async function pushForRow(kind: "notification" | "message", id: string) {
  if (kind === "notification") {
    const n = await prisma.notification.findUnique({
      where: { id },
      include: { actor: { select: { displayName: true } } },
    });
    if (!n || n.isRead) return null;
    const text = NOTIFICATION_TEXT[n.type];
    const name = n.actor?.displayName ?? "FLIQ";
    const body =
      n.type === "capsule" && !n.actor
        ? `Your time capsule is open: ${n.commentText ?? ""}`
        : n.type === "capsule_failed"
          ? `We couldn't deliver your time capsule to ${n.commentText ?? "someone"}.`
          : (n.type === "dna" || n.type === "proof") && !n.actor
            ? n.commentText || "You have a new update."
            : n.type === "capsule_cancelled" && !n.actor
            ? `A time capsule for you was cancelled: ${n.commentText ?? ""}`
            : text
          ? `${name} ${text(n.commentText ?? "")}`
          : n.commentText || "You have a new update.";
    return pushToUsers([n.recipientId], {
      title: "FLIQ",
      body: clip(body),
      data: {
        kind: "notification",
        type: n.type,
        ...(n.liveStreamId ? { liveId: n.liveStreamId } : {}),
        ...(n.capsuleId ? { capsuleId: n.capsuleId } : {}),
        ...(n.type === "dna" && n.videoId ? { dnaVideoId: n.videoId } : {}),
        ...(n.coProjectId ? { coProjectId: n.coProjectId } : {}),
      },
    });
  }

  const m = await prisma.message.findUnique({
    where: { id },
    include: {
      sender: { select: { displayName: true } },
      conversation: {
        select: { isGroup: true, name: true, participants: { select: { userId: true, muted: true, isRequest: true } } },
      },
    },
  });
  // An opened capsule's chat message: its notification already pushed.
  if (!m || m.isDeleted || m.type === "capsule") return null;
  const recipients = m.conversation.participants.filter((p) => p.userId !== m.senderId && !p.muted).map((p) => p.userId);
  const preview =
    m.text?.trim() ||
    ({ image: "Sent a photo", video: "Sent a video", audio: "Sent a voice message", gif: "Sent a GIF" } as Record<string, string>)[m.type] ||
    "Shared a post";
  const title = m.conversation.isGroup ? `${m.sender.displayName} in ${m.conversation.name ?? "a group"}` : m.sender.displayName;
  return pushToUsers(recipients, {
    title,
    body: clip(preview),
    // A call message rings: tapping it opens the incoming call.
    data: { kind: "message", conversationId: m.conversationId, ...(m.type === "call" && m.callId ? { callId: m.callId } : {}) },
  });
}

/** Points the database's push calls at this website (Admin → Services test). */
export async function connectPushHook(): Promise<{ url: string; databaseCanCall: boolean }> {
  const appUrl = process.env.NEXT_PUBLIC_APP_URL?.replace(/\/+$/, "");
  if (!appUrl) throw new Error("Set NEXT_PUBLIC_APP_URL first");
  const url = `${appUrl}/api/push/hook`;
  await prisma.pushHook.upsert({
    where: { id: "default" },
    create: { id: "default", url, secret: randomBytes(24).toString("hex") },
    update: { url },
  });
  const net = await prisma.$queryRaw<{ ok: boolean }[]>`SELECT to_regnamespace('net') IS NOT NULL AS ok`;
  return { url, databaseCanCall: Boolean(net[0]?.ok) };
}

/** Checks the secret the database sends with each push call. */
export async function pushHookSecretMatches(given: string | null) {
  if (!given) return false;
  const hook = await prisma.pushHook.findUnique({ where: { id: "default" }, select: { secret: true } });
  if (!hook) return false;
  const a = Buffer.from(hook.secret);
  const b = Buffer.from(given);
  return a.length === b.length && timingSafeEqual(a, b);
}
