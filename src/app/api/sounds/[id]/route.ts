import { getCurrentUser } from "@/lib/auth";
import { withErrorHandling } from "@/lib/api";
import { getSound } from "@/lib/sound-handlers";
import { send } from "@/lib/route-reply-next";

/** A sound's page: the sound, whether you saved it, and videos made with it. */
export const GET = withErrorHandling<{ id: string }>(async (_req, { params }) => {
  const viewer = await getCurrentUser();
  return send(await getSound(viewer?.id ?? null, params.id));
});
