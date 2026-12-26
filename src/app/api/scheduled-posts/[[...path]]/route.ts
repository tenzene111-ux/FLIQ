import { withAuth } from "@/lib/api";
import { send } from "@/lib/route-reply-next";
import { scheduledPosts } from "@/lib/scheduled-posts";

// Your posts waiting to go out (/api/scheduled-posts/...). The handlers are
// shared with the AWS API (src/lib/scheduled-posts.ts), whose timer publishes them.
const route = withAuth<{ path?: string[] }>(async (req, { user, params }) => {
  const body = req.method === "PATCH" ? await req.json().catch(() => null) : null;
  return send(await scheduledPosts(req.method, params.path ?? [], user.id, body));
});
export { route as GET, route as POST, route as PATCH };
