import type { Metadata } from "next";
import { getCurrentUser } from "@/lib/auth";
import { portals } from "@/lib/portals-handlers";
import { appLink, PortalCard, PortalMessage, type PortalCardData, type PortalPerson } from "@/components/portals/PortalViews";

// A FLIQ PORTALS journey opened in a browser: its steps in order.
export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "FLIQ journey", robots: { index: false } };

export default async function JourneyPage({
  params,
  searchParams,
}: {
  params: Promise<{ code: string }>;
  searchParams: Promise<{ k?: string }>;
}) {
  const [{ code }, q] = await Promise.all([params, searchParams]);
  const user = await getCurrentUser().catch(() => null);
  const r = await portals("GET", ["j", code], user ? { id: user.id, isAdmin: user.isAdmin } : null, null, { k: q.k ?? null });
  const b = r.body as {
    error?: string;
    journey?: { title: string; description: string | null; url: string; owner: PortalPerson | null; steps: { label: string | null; portal: PortalCardData }[] };
  };
  if (r.status !== 200 || !b.journey) {
    return <PortalMessage title="Journey not found" text={b.error ?? "This journey doesn't exist or isn't shared with you. Open it in the FLIQ app while signed in."} />;
  }
  const j = b.journey;
  return (
    <div className="px-4 py-4 flex flex-col gap-4">
      <div>
        <p className="text-white text-xl font-bold">{j.title}</p>
        {j.description ? <p className="text-muted text-sm mt-1">{j.description}</p> : null}
        {j.owner ? <p className="text-muted-2 text-xs mt-1">A journey by @{j.owner.username} · {j.steps.length} steps</p> : null}
      </div>
      <a href={appLink(j.url)} className="text-center rounded-xl bg-primary text-white font-semibold py-2.5">
        Start in the FLIQ app
      </a>
      {j.steps.map((s, i) => (
        <PortalCard key={s.portal.code} p={{ ...s.portal, title: s.label || s.portal.title }} step={`Step ${i + 1}`} />
      ))}
    </div>
  );
}
