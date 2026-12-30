import { withAuth } from "@/lib/api";
import { liveSettings } from "@/lib/live-settings";
import { send } from "@/lib/route-reply-next";

// The host's LIVE settings: comments, slow mode, blocked words, gifts, guests.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => send(await liveSettings("GET", params.id, user.id, null)));
export const PATCH = withAuth<{ id: string }>(async (req, { user, params }) => send(await liveSettings("PATCH", params.id, user.id, await req.json().catch(() => null))));
