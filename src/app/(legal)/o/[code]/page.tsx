import type { Metadata } from "next";
import { getCurrentUser } from "@/lib/auth";
import { opportunity } from "@/lib/opportunity-handlers";
import { PortalMessage } from "@/components/portals/PortalViews";

// A FLIQ OPPORTUNITY listing opened in a browser (the app opens these itself).
// Shows only what the marketplace would show whoever is looking.
export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "FLIQ opportunity", robots: { index: false } };

type ListingBody = {
  error?: string;
  listing?: {
    code: string;
    kindLabel: string;
    title: string;
    description: string;
    category: string;
    skills: string[];
    budgetCoins: number;
    remote: boolean;
    location: string | null;
    status: string;
    owner: { username: string; displayName: string } | null;
  };
};

export default async function OpportunityPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const user = await getCurrentUser().catch(() => null);
  const r = await opportunity("GET", [code], user ? { id: user.id, isAdmin: user.isAdmin } : null, null, {});
  const b = r.body as ListingBody;
  const l = b.listing;
  if (r.status !== 200 || !l) {
    return <PortalMessage title="Listing not found" text={b.error ?? "This listing doesn't exist or is no longer open."} />;
  }
  return (
    <div className="px-4 py-4 flex flex-col gap-3">
      <p className="text-xs font-semibold tracking-wide text-primary">
        FLIQ {l.kindLabel} · {l.category} · {l.status === "open" ? "Open" : "Closed"}
      </p>
      <p className="text-white text-2xl font-bold">{l.title}</p>
      {l.owner ? (
        <p className="text-muted text-sm">
          Posted by {l.owner.displayName} (@{l.owner.username})
        </p>
      ) : null}
      <p className="text-white/90 text-sm whitespace-pre-line">{l.description}</p>
      <p className="text-muted text-sm">
        {l.budgetCoins > 0 ? `Budget: ${l.budgetCoins} coins` : "Budget to agree"} · {l.remote ? "Remote" : (l.location ?? "In person")}
        {l.skills.length ? ` · ${l.skills.join(", ")}` : ""}
      </p>
      <p className="text-muted text-sm">
        Open this link on your phone to apply in the FLIQ app. Payments are held by FLIQ until each part of the work is approved.
      </p>
    </div>
  );
}
