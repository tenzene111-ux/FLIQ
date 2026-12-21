import type { Metadata } from "next";
import { getCurrentUser } from "@/lib/auth";
import { dream } from "@/lib/dream-handlers";
import { PortalMessage } from "@/components/portals/PortalViews";

// A FLIQ DREAM story opened in a browser (the app opens these itself). Shows
// only what the dream's sharing allows, always with its AI label.
export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "FLIQ dream", robots: { index: false } };

type DreamBody = {
  error?: string;
  dream?: {
    title: string | null;
    logline: string | null;
    status: string;
    ai: string;
    owner: { username: string; displayName: string } | null;
    startScene: string | null;
    scenes: { key: string; title: string; narration: string; imageUrl: string | null }[];
  };
};

export default async function DreamPage({ params, searchParams }: { params: Promise<{ code: string }>; searchParams: Promise<{ k?: string }> }) {
  const { code } = await params;
  const { k } = await searchParams;
  const user = await getCurrentUser().catch(() => null);
  const r = await dream("GET", [code.toUpperCase()], user ? { id: user.id, isAdmin: user.isAdmin } : null, null, { k: k ?? null });
  const d = (r.body as DreamBody).dream;
  if (r.status !== 200 || !d) {
    return <PortalMessage title="Dream not found" text="This dream doesn't exist, or it isn't shared with you." />;
  }
  const first = d.scenes.find((s) => s.key === d.startScene) ?? d.scenes[0];
  return (
    <div className="px-4 py-4 flex flex-col gap-3">
      <p className="text-xs font-semibold tracking-wide text-primary">FLIQ DREAM · interactive AI story</p>
      <p className="text-white text-2xl font-bold">{d.title ?? "A dream in the making"}</p>
      {d.owner ? (
        <p className="text-muted text-sm">
          Dreamed up by {d.owner.displayName} (@{d.owner.username})
        </p>
      ) : null}
      <p className="text-xs rounded-lg border border-primary/40 bg-primary/10 px-3 py-2 text-white/90">{d.ai}</p>
      {d.logline ? <p className="text-white/90 text-sm">{d.logline}</p> : null}
      {first?.imageUrl ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={first.imageUrl} alt={`AI picture: ${first.title}`} className="w-full max-w-sm rounded-xl" />
      ) : null}
      {first ? <p className="text-white/80 text-sm whitespace-pre-line">{first.narration}</p> : null}
      <p className="text-muted text-sm">Open this link on your phone to play it in the FLIQ app and choose what happens next.</p>
    </div>
  );
}
