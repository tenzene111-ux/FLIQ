"use client";

import { useState } from "react";
import Link from "next/link";
import { CheckCircle2, Circle, Gem, Banknote, Megaphone, ChevronRight } from "lucide-react";
import { SettingsSubpage } from "@/components/settings/SettingsSubpage";
import { Button } from "@/components/ui/Button";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { ErrorState } from "@/components/ui/ErrorState";
import { PayoutBreakdown } from "@/components/settings/PayoutBreakdown";
import { useMonetization } from "@/components/settings/useMonetization";
import { formatMoney } from "@/lib/money-rules";
import { toast } from "@/store/toast";
import { formatCount, cn } from "@/lib/utils";

export default function MonetizationPage() {
  const { data, error, reload } = useMonetization();
  const [adult, setAdult] = useState(false);
  const [joining, setJoining] = useState(false);

  async function join() {
    setJoining(true);
    const res = await fetch("/api/creator/monetization/join", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ confirmAdult: adult }),
    }).catch(() => null);
    const d = await res?.json().catch(() => null);
    setJoining(false);
    if (res?.ok) {
      toast("success", "Welcome to Fliq monetization!");
      reload();
    } else toast("error", d?.error || "Couldn't join right now");
  }

  return (
    <SettingsSubpage title="Monetization">
      <div className="px-4 flex flex-col gap-4 pb-10">
        {error && <ErrorState title="Couldn't load monetization" onRetry={reload} />}
        {!data && !error && <ListRowSkeleton />}
        {data && (
          <>
            <div className="rounded-2xl bg-gradient-brand-diag p-5">
              <p className="text-white/80 text-xs uppercase tracking-wide font-medium">Gift earnings you can cash out</p>
              <p className="text-white text-3xl font-bold mt-1">{formatMoney(data.earnings.cashableCents)}</p>
              <p className="text-white/80 text-xs mt-1 flex items-center gap-1">
                <Gem size={12} /> {formatCount(data.earnings.cashableDiamonds)} diamonds · you keep {data.creatorSharePercent}% of every gift
              </p>
              <div className="grid grid-cols-2 gap-3 mt-4 text-white">
                <div>
                  <p className="text-white/70 text-[11px]">Last 30 days</p>
                  <p className="font-semibold">{formatCount(data.earnings.last30DaysDiamonds)} diamonds</p>
                </div>
                <div>
                  <p className="text-white/70 text-[11px]">All time</p>
                  <p className="font-semibold">{formatMoney(data.earnings.lifetimeCents)}</p>
                </div>
              </div>
            </div>

            <PayoutBreakdown data={data.payouts.breakdown} />

            {data.joined ? (
              <div className="flex flex-col rounded-2xl border border-border overflow-hidden">
                <Link href="/settings/payouts" className="flex items-center gap-3 px-4 py-3.5 hover:bg-white/5">
                  <Banknote size={18} className="text-white" />
                  <span className="flex-1 text-white text-sm">Cash out to your bank</span>
                  <ChevronRight size={16} className="text-muted" />
                </Link>
                <Link href="/settings/promote" className="flex items-center gap-3 px-4 py-3.5 hover:bg-white/5 border-t border-border">
                  <Megaphone size={18} className="text-white" />
                  <span className="flex-1 text-white text-sm">Promote a video</span>
                  <ChevronRight size={16} className="text-muted" />
                </Link>
              </div>
            ) : (
              <div className="rounded-2xl border border-border p-4">
                <h2 className="text-white font-semibold">Join the creator program</h2>
                <p className="text-muted text-sm mt-1">
                  Turn LIVE gifts into real money. Fans send gifts during your LIVEs, and you keep {data.creatorSharePercent}% of their value.
                </p>
                <ul className="mt-3 flex flex-col gap-2">
                  {data.eligibility.checks.map((c) => (
                    <li key={c.id} className="flex items-center gap-2 text-sm">
                      {c.met ? <CheckCircle2 size={16} className="text-success" /> : <Circle size={16} className="text-muted" />}
                      <span className={cn(c.met ? "text-white" : "text-muted")}>{c.label}</span>
                      {!c.met && (
                        <span className="text-muted text-xs ml-auto">
                          {formatCount(c.have)} / {formatCount(c.need)}
                        </span>
                      )}
                    </li>
                  ))}
                </ul>
                {data.eligibility.eligible && (
                  <>
                    <label className="flex items-center gap-2 mt-4 text-sm text-white">
                      <input type="checkbox" checked={adult} onChange={(e) => setAdult(e.target.checked)} />
                      I confirm I&apos;m 18 or older
                    </label>
                    <Button className="mt-3 w-full" onClick={join} disabled={!adult || joining}>
                      {joining ? "Joining..." : "Join"}
                    </Button>
                  </>
                )}
              </div>
            )}
          </>
        )}
      </div>
    </SettingsSubpage>
  );
}
