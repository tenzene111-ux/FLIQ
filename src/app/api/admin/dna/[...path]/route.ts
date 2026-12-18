import { dnaRoute } from "@/lib/dna-next";
import { dnaAdmin } from "@/lib/dna-handlers";

// FLIQ DNA for the team: copyright claims to decide.
const route = dnaRoute<{ path?: string[] }>(() => (method, path, viewer, body, req) =>
  dnaAdmin(method, path, viewer, body, { status: req.nextUrl.searchParams.get("status") }));
export { route as GET, route as POST };
