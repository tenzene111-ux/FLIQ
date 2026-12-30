import type { Metadata } from "next";
import { getCurrentUser } from "@/lib/auth";
import { portals } from "@/lib/portals-handlers";
import { PortalCard, PortalMessage, type PortalCardData } from "@/components/portals/PortalViews";

// A FLIQ PORTALS link opened in a browser (the app opens these itself).
// Shows the portal's card only when it's shared with whoever is looking.
export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "FLIQ portal", robots: { index: false } };

export default async function PortalPage({
  params,
  searchParams,
}: {
  params: Promise<{ code: string }>;
  searchParams: Promise<{ k?: string; j?: string }>;
}) {
  const [{ code }, q] = await Promise.all([params, searchParams]);
  const user = await getCurrentUser().catch(() => null);
  const r = await portals("GET", ["p", code], user ? { id: user.id, isAdmin: user.isAdmin } : null, null, { k: q.k ?? null, j: q.j ?? null });
  const b = r.body as { error?: string; portal?: PortalCardData; journey?: { title: string; step: number; total: number } | null };
  if (r.status !== 200 || !b.portal) {
    return <PortalMessage title="Portal not found" text={b.error ?? "This portal doesn't exist or isn't shared with you. Open it in the FLIQ app while signed in."} />;
  }
  return (
    <div className="px-4 py-4 flex flex-col gap-4">
      {b.journey ? <p className="text-muted text-sm">{b.journey.title}</p> : null}
      <PortalCard p={b.portal} step={b.journey ? `Step ${b.journey.step + 1} of ${b.journey.total}` : undefined} />
    </div>
  );
}
