"use client";

import { Suspense, useEffect, useState } from "react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { Banknote, ShieldCheck } from "lucide-react";
import { SettingsSubpage } from "@/components/settings/SettingsSubpage";
import { Button } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { ErrorState } from "@/components/ui/ErrorState";
import { PayoutBreakdown } from "@/components/settings/PayoutBreakdown";
import { useMonetization } from "@/components/settings/useMonetization";
import { formatMoney } from "@/lib/money-rules";
import { toast } from "@/store/toast";
import { formatTimeAgo, cn } from "@/lib/utils";

function PayoutsInner() {
  const { data, error, reload } = useMonetization();
  const [busy, setBusy] = useState(false);
  const params = useSearchParams();
  const router = useRouter();

  useEffect(() => {
    const status = params.get("onboarding");
    if (!status) return;
    if (status === "done") toast("success", "Payout details saved");
    router.replace("/settings/payouts");
  }, [params, router]);

  async function post(url: string) {
    setBusy(true);
    const res = await fetch(url, { method: "POST" }).catch(() => null);
    const d = await res?.json().catch(() => null);
    setBusy(false);
    return { ok: !!res?.ok, d };
  }

  async function connect() {
    const { ok, d } = await post("/api/creator/payouts/onboard");
    if (ok && d?.url) window.location.assign(d.url);
    else toast("error", d?.error || "Couldn't open payout setup");
  }

  async function withdraw() {
    const { ok, d } = await post("/api/creator/payouts/withdraw");
    if (ok) {
      toast("success", `${formatMoney(d.amountCents)} is on its way to your bank`);
      reload();
    } else toast("error", d?.error || "Couldn't cash out");
  }

  if (error) return <ErrorState title="Couldn't load payouts" onRetry={reload} />;
  if (!data) return <ListRowSkeleton />;
  if (!data.joined) {
    return (
      <EmptyState
        icon={Banknote}
        title="Join monetization first"
        description="Payouts open up once you've joined the creator program."
        action={
          <Link href="/settings/monetization">
            <Button>See requirements</Button>
          </Link>
        }
      />
    );
  }
  if (!data.payouts.available) {
    return <EmptyState icon={Banknote} title="Payouts aren't switched on yet" description="Fliq hasn't enabled bank payouts yet. Your earnings are safe and will be here." />;
  }

  const canWithdraw = data.payouts.enabled && data.earnings.cashableCents >= data.payouts.minCents;
  return (
    <div className="px-4 flex flex-col gap-4 pb-10">
      <div className="rounded-2xl border border-border p-4">
        <p className="text-muted text-xs">Available to cash out</p>
        <p className="text-white text-3xl font-bold">{formatMoney(data.earnings.cashableCents)}</p>
        {!data.payouts.enabled ? (
          <>
            <p className="text-muted text-sm mt-2">Add your bank details with Stripe, our payments partner. Fliq never sees your bank details.</p>
            <Button className="mt-3 w-full" onClick={connect} disabled={busy}>
              <ShieldCheck size={16} /> {data.payouts.connected ? "Finish payout setup" : "Set up payouts"}
            </Button>
          </>
        ) : (
          <>
            <Button className="mt-3 w-full" onClick={withdraw} disabled={!canWithdraw || busy}>
              {busy ? "Sending..." : "Cash out"}
            </Button>
            {!canWithdraw && (
              <p className="text-muted text-xs mt-2">You can cash out once you have at least {formatMoney(data.payouts.minCents)}.</p>
            )}
            <button className="text-fliq-magenta text-xs mt-3" onClick={connect} disabled={busy}>
              Update bank details
            </button>
          </>
        )}
      </div>
      <PayoutBreakdown data={data.payouts.breakdown} />
      <h2 className="text-white font-semibold text-sm">History</h2>
      {data.payouts.history.length === 0 ? (
        <p className="text-muted text-sm">No payouts yet.</p>
      ) : (
        <ul className="flex flex-col divide-y divide-border">
          {data.payouts.history.map((p) => (
            <li key={p.id} className="flex items-center justify-between py-3 text-sm">
              <span className="text-white">{formatMoney(p.amountCents - p.bankFeeCents - p.taxCents, p.currency)}</span>
              <span className={cn("text-xs", p.status === "paid" ? "text-success" : p.status === "failed" ? "text-danger" : "text-muted")}>
                {p.status === "paid" ? "Sent" : p.status === "failed" ? "Failed, coins returned" : "Processing"} · {formatTimeAgo(p.createdAt)}
              </span>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export default function PayoutsPage() {
  return (
    <SettingsSubpage title="Payouts">
      <Suspense fallback={<ListRowSkeleton />}>
        <PayoutsInner />
      </Suspense>
    </SettingsSubpage>
  );
}
