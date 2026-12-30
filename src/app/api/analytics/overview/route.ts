import { NextRequest } from "next/server";
import { withAuth, jsonOk } from "@/lib/api";
import { creatorOverview } from "@/lib/creator-analytics";

export const GET = withAuth(async (req: NextRequest, { user }) => {
  const q = req.nextUrl.searchParams;
  return jsonOk(await creatorOverview(user.id, q.get("range") || "7", q.get("from"), q.get("to")));
});
