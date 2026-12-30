"use client";

import { Suspense, useEffect, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { Megaphone } from "lucide-react";
import { SettingsSubpage } from "@/components/settings/SettingsSubpage";
import { Button } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { formatMoney } from "@/lib/money-rules";
import { toast } from "@/store/toast";
import { formatCount, cn } from "@/lib/utils";

interface VideoBrief {
  id: string;
  caption: string;
  thumbnailUrl: string;
}
interface PromoteData {
  available: boolean;
  packages: { id: string; budgetCents: number; targetViews: number }[];
  promotions: { id: string; status: string; budgetCents: number; currency: string; targetViews: number; deliveredViews: number; video: VideoBrief }[];
  videos: VideoBrief[];
}

function PromoteInner() {
  const [data, setData] = useState<PromoteData | null>(null);
  const [videoId, setVideoId] = useState<string | null>(null);
  const [packageId, setPackageId] = useState<string>("p10");
  const [busy, setBusy] = useState(false);
  const params = useSearchParams();
  const router = useRouter();

  function load() {
    fetch("/api/promotions", { cache: "no-store" })
      .then((r) => r.json())
      .then(setData)
      .catch(() => setData({ available: false, packages: [], promotions: [], videos: [] }));
  }
  useEffect(load, []);

  useEffect(() => {
    const status = params.get("promotion");
    if (!status) return;
    if (status === "success") {
      toast("success", "Payment received. Your promotion is starting.");
      setTimeout(load, 2000);
    } else toast("info", "Promotion cancelled");
    router.replace("/settings/promote");
  }, [params, router]);

  async function start() {
    if (!videoId) return;
    setBusy(true);
    const res = await fetch("/api/promotions", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ videoId, packageId }),
    }).catch(() => null);
    const d = await res?.json().catch(() => null);
    setBusy(false);
    if (res?.ok && d?.url) window.location.assign(d.url);
    else toast("error", d?.error || "Couldn't start checkout");
  }

  if (!data) return <ListRowSkeleton />;
  if (!data.available) {
    return <EmptyState icon={Megaphone} title="Promote isn't switched on yet" description="Fliq hasn't enabled card payments yet." />;
  }

  return (
    <div className="px-4 flex flex-col gap-5 pb-10">
      <p className="text-muted text-sm">
        Show one of your videos to more people in For You. It&apos;s labelled &quot;Promoted&quot; and stops once it reaches the views you paid for.
      </p>

      <section>
        <h2 className="text-white font-semibold text-sm mb-2">1. Pick a video</h2>
        {data.videos.length === 0 ? (
          <p className="text-muted text-sm">Post a public video first.</p>
        ) : (
          <div className="grid grid-cols-3 gap-1.5">
            {data.videos.map((v) => (
              <button
                key={v.id}
                onClick={() => setVideoId(v.id)}
                className={cn("relative aspect-[9/16] rounded-lg overflow-hidden border-2", videoId === v.id ? "border-fliq-magenta" : "border-transparent")}
              >
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={v.thumbnailUrl} alt={v.caption} className="absolute inset-0 w-full h-full object-cover" />
              </button>
            ))}
          </div>
        )}
      </section>

      <section>
        <h2 className="text-white font-semibold text-sm mb-2">2. Choose a budget</h2>
        <div className="grid grid-cols-2 gap-2">
          {data.packages.map((p) => (
            <button
              key={p.id}
              onClick={() => setPackageId(p.id)}
              className={cn("rounded-xl border p-3 text-left", packageId === p.id ? "border-fliq-magenta bg-white/5" : "border-border")}
            >
              <p className="text-white font-semibold">{formatMoney(p.budgetCents)}</p>
              <p className="text-muted text-xs">~{formatCount(p.targetViews)} extra views</p>
            </button>
          ))}
        </div>
      </section>

      <Button onClick={start} disabled={!videoId || busy}>
        {busy ? "Opening checkout..." : "Pay and promote"}
      </Button>

      {data.promotions.length > 0 && (
        <section>
          <h2 className="text-white font-semibold text-sm mb-2">Your promotions</h2>
          <ul className="flex flex-col gap-2">
            {data.promotions.map((p) => {
              const pct = Math.min(100, Math.round((p.deliveredViews / p.targetViews) * 100));
              return (
                <li key={p.id} className="flex items-center gap-3">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={p.video.thumbnailUrl} alt="" className="w-10 h-14 rounded object-cover" />
                  <div className="flex-1 min-w-0">
                    <p className="text-white text-sm truncate">{p.video.caption || "Untitled video"}</p>
                    <div className="h-1.5 rounded-full bg-white/10 mt-1.5 overflow-hidden">
                      <div className="h-full bg-fliq-magenta" style={{ width: `${pct}%` }} />
                    </div>
                    <p className="text-muted text-[11px] mt-1">
                      {formatCount(p.deliveredViews)} / {formatCount(p.targetViews)} views · {formatMoney(p.budgetCents, p.currency)} ·{" "}
                      {p.status === "active" ? "Running" : p.status === "completed" ? "Finished" : "Payment failed"}
                    </p>
                  </div>
                </li>
              );
            })}
          </ul>
        </section>
      )}
    </div>
  );
}

export default function PromotePage() {
  return (
    <SettingsSubpage title="Promote Video">
      <Suspense fallback={<ListRowSkeleton />}>
        <PromoteInner />
      </Suspense>
    </SettingsSubpage>
  );
}
