import { prisma } from "@/lib/db";
import { buildRoomPass, isAgoraConfigured } from "@/lib/agora";
import { afterMessageSent } from "@/lib/messaging";
import type { Call } from "@prisma/client";

/**
 * Voice and video calls in one-to-one chats. Agora carries the sound and
 * pictures (channel = the call id); this file keeps the call's state and the
 * "call" message in the chat that shows how it went. The database tells
 * both phones about every change live (fliq_call_signal), and the call
 * message's push notification rings the other phone when the app is closed.
 */

/** How long a call rings before it counts as missed. */
export const RING_SECONDS = 45;

export function callsConfigured() {
  return isAgoraConfigured();
}

export function serializeCall(c: Call) {
  return {
    id: c.id,
    conversationId: c.conversationId,
    callerId: c.callerId,
    type: c.type,
    status: c.status,
    createdAt: c.createdAt.toISOString(),
    answeredAt: c.answeredAt?.toISOString() ?? null,
    endedAt: c.endedAt?.toISOString() ?? null,
  };
}

export function callPass(callId: string, userId: string) {
  const p = buildRoomPass(callId, userId, "publisher");
  return { appId: p.appId, channel: p.channel, uid: p.uid, token: p.token };
}

function minutes(seconds: number) {
  const m = Math.floor(seconds / 60);
  const s = Math.floor(seconds % 60);
  return `${m}:${String(s).padStart(2, "0")}`;
}

/** The words on the call's message in the chat. */
export function callMessageText(c: Pick<Call, "type" | "status" | "answeredAt" | "endedAt">) {
  const kind = c.type === "video" ? "video call" : "voice call";
  switch (c.status) {
    case "ringing":
      return c.type === "video" ? "📹 Incoming video call" : "📞 Incoming voice call";
    case "active":
      return `${c.type === "video" ? "📹" : "📞"} ${kind[0].toUpperCase()}${kind.slice(1)} in progress`;
    case "missed":
      return `Missed ${kind}`;
    case "declined":
      return `Declined ${kind}`;
    default: {
      const secs = c.answeredAt && c.endedAt ? (c.endedAt.getTime() - c.answeredAt.getTime()) / 1000 : 0;
      return `${kind[0].toUpperCase()}${kind.slice(1)} · ${minutes(secs)}`;
    }
  }
}

async function syncMessage(c: Call) {
  await prisma.message.updateMany({ where: { callId: c.id }, data: { text: callMessageText(c) } });
}

/** Changes a call's status and its chat message together. */
export async function setCallStatus(id: string, status: "active" | "ended" | "missed" | "declined") {
  const now = new Date();
  const call = await prisma.call.update({
    where: { id },
    data: {
      status,
      ...(status === "active" ? { answeredAt: now } : { endedAt: now }),
    },
  });
  await syncMessage(call);
  return call;
}

/** A call that rang too long without an answer becomes missed. */
export async function freshCall(id: string) {
  const call = await prisma.call.findUnique({ where: { id } });
  if (call && call.status === "ringing" && Date.now() - call.createdAt.getTime() > RING_SECONDS * 1000) {
    return setCallStatus(id, "missed");
  }
  return call;
}

/** Starts ringing the other person in a one-to-one chat. */
export async function startCall(conversationId: string, callerId: string, type: "voice" | "video") {
  // Only one call at a time per chat: stop any old one still ringing or on.
  const old = await prisma.call.findMany({ where: { conversationId, status: { in: ["ringing", "active"] } } });
  for (const o of old) await setCallStatus(o.id, o.status === "ringing" ? "missed" : "ended");

  const call = await prisma.call.create({ data: { conversationId, callerId, type } });
  await prisma.message.create({
    data: { conversationId, senderId: callerId, type: "call", callId: call.id, text: callMessageText(call) },
  });
  await afterMessageSent(conversationId, callerId);
  return call;
}

/** The call, if the user is in its chat. */
export async function callForMember(id: string, userId: string) {
  const call = await freshCall(id);
  if (!call) return null;
  const member = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: call.conversationId, userId } },
  });
  return member ? call : null;
}
