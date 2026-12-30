import type { Metadata } from "next";
import { getCurrentUser } from "@/lib/auth";
import { eventverse } from "@/lib/eventverse-handlers";
import { PortalMessage } from "@/components/portals/PortalViews";

// A FLIQ EVENTVERSE link opened in a browser (the app opens these itself).
// Shows the event only when whoever is looking may see it.
export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "FLIQ event", robots: { index: false } };

type EventBody = {
  error?: string;
  event?: {
    code: string;
    title: string;
    description: string | null;
    category: string;
    startsAt: string;
    status: string;
    ticketCoins: number;
    registered: number;
    owner: { username: string; displayName: string };
    rooms: { id: string; name: string; live: boolean }[];
  };
};

export default async function EventPage({
  params,
  searchParams,
}: {
  params: Promise<{ code: string }>;
  searchParams: Promise<{ k?: string }>;
}) {
  const [{ code }, q] = await Promise.all([params, searchParams]);
  const user = await getCurrentUser().catch(() => null);
  const r = await eventverse("GET", [code], user ? { id: user.id, isAdmin: user.isAdmin } : null, null, { k: q.k ?? null });
  const b = r.body as EventBody;
  const e = b.event;
  if (r.status !== 200 || !e) {
    return <PortalMessage title="Event not found" text={b.error ?? "This event doesn't exist or isn't shared with you. Open it in the FLIQ app while signed in."} />;
  }
  const when = new Date(e.startsAt).toUTCString().replace(" GMT", " UTC");
  return (
    <div className="px-4 py-4 flex flex-col gap-3">
      <p className="text-xs font-semibold tracking-wide text-primary">
        FLIQ event · {e.category} · {e.status === "live" ? "Live now" : e.status === "ended" ? "Ended" : e.status === "cancelled" ? "Cancelled" : "Upcoming"}
      </p>
      <p className="text-white text-2xl font-bold">{e.title}</p>
      <p className="text-muted text-sm">
        Hosted by {e.owner.displayName} (@{e.owner.username}) · {when}
      </p>
      {e.description ? <p className="text-white/90 text-sm whitespace-pre-line">{e.description}</p> : null}
      <p className="text-muted text-sm">
        {e.ticketCoins > 0 ? `Ticket: ${e.ticketCoins} coins` : "Free"} · {e.registered} going · {e.rooms.length} {e.rooms.length === 1 ? "room" : "rooms"}
      </p>
      <p className="text-muted text-sm">Open this link on your phone to register and watch in the FLIQ app.</p>
    </div>
  );
}
