import { NextRequest } from "next/server";
import { withAuth, jsonOk } from "@/lib/api";
import { PUBLIC_USER_SELECT } from "@/lib/auth";
import { inboxTab, listConversations } from "@/lib/messaging";

export const GET = withAuth(async (req: NextRequest, { user }) => {
  const tab = inboxTab(req.nextUrl.searchParams.get("tab"));
  const conversations = await listConversations(user.id, tab, PUBLIC_USER_SELECT);
  return jsonOk({ conversations });
});
