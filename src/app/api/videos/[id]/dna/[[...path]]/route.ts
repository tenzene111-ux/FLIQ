import { dnaRoute } from "@/lib/dna-next";
import { videoDna } from "@/lib/dna-handlers";

// FLIQ DNA for one video: lineage, credits, rights, remix requests, claims,
// gifts. Shared with the AWS API (src/lib/dna-handlers.ts).
const route = dnaRoute<{ id: string; path?: string[] }>((p) => (method, path, viewer, body) => videoDna(method, p.id, path, viewer, body));
export { route as GET, route as POST, route as PUT, route as PATCH, route as DELETE };
