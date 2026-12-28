import { withAuth, jsonOk } from "@/lib/api";
import { status } from "@/lib/two-step";

export const GET = withAuth(async (_req, { user }) => jsonOk(await status(user.id)));
