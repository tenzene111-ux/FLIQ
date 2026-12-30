import { kv } from "@/lib/kv";

// "Is typing" signal per conversation, in the shared store: each typist is
// stored with an expiry time and readers only see unexpired ones.

const TTL_MS = 4000;
const key = (conversationId: string) => `typing:${conversationId}`;

export async function setTyping(conversationId: string, userId: string) {
  await kv().zadd(key(conversationId), Date.now() + TTL_MS, userId, 60_000);
}

export async function getTypingUsers(conversationId: string, excludeUserId: string): Promise<string[]> {
  const users = await kv().zrangeFrom(key(conversationId), Date.now());
  return users.filter((u) => u !== excludeUserId);
}
