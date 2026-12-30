import { dnaRoute } from "@/lib/dna-next";
import { dnaInbox } from "@/lib/dna-handlers";

// FLIQ DNA across videos: your remix requests, credits and claims.
const route = dnaRoute<{ path?: string[] }>(() => (method, path, viewer, body, req) =>
  dnaInbox(method, path, viewer, body, { box: req.nextUrl.searchParams.get("box") }));
export { route as GET, route as POST };
