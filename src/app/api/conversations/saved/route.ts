import { withAuth, jsonOk } from "@/lib/api";
import { getOrCreateSavedConversation } from "@/lib/messaging";

/** Opens your private "Saved Messages" chat (made the first time). */
export const POST = withAuth(async (_req, { user }) => {
  const conversationId = await getOrCreateSavedConversation(user.id);
  return jsonOk({ conversationId });
});
