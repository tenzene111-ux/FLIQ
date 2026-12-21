"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { Handshake } from "lucide-react";
import { ErrorState } from "@/components/ui/ErrorState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { EmptyState } from "@/components/ui/EmptyState";
import { toast } from "@/store/toast";
import { cn, formatTimeAgo } from "@/lib/utils";

// FLIQ OPPORTUNITY for the team: listings a fraud rule or reports put on
// hold, open disputes (coins stay held until decided), and fraud flags.

interface Person { username: string; displayName: string }
interface Held { code: string; kindLabel: string; title: string; description: string; budgetCoins: number; owner: Person | null; holdReason: string | null }
interface Dispute {
  id: string;
  contractCode: string;
  contractTitle: string;
  openedBy: "client" | "creator";
  reason: string;
  details: string;
  milestone: { id: string; title: string; coins: number; submissionNote: string | null; submissionLink: string | null } | null;
  createdAt: string;
}
interface MarketFlag { id: string; targetType: string; targetId: string; reason: string; detail: string | null; source: string; createdAt: string }
interface AdminData { held: Held[]; disputes: Dispute[]; flags: MarketFlag[] }

const REASON: Record<string, string> = {
  not_delivered: "Not delivered",
  not_as_agreed: "Not what was agreed",
  late: "Late",
  unresponsive: "Stopped replying",
  other: "Other",
};

export default function AdminMarketplacePage() {
  const [tab, setTab] = useState<"disputes" | "held" | "flags">("disputes");
  const [data, setData] = useState<AdminData | null>(null);
  const [error, setError] = useState(false);
  const [notes, setNotes] = useState<Record<string, { note: string; pct: string }>>({});

  function load() {
    setError(false);
    setData(null);
    fetch("/api/opportunity/admin")
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then(setData)
      .catch(() => setError(true));
  }

  useEffect(load, []);

  async function post(url: string, body: object, done: string) {
    const res = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    const d = await res.json().catch(() => ({}));
    if (!res.ok) {
      toast("error", d.error ?? "Couldn't save");
      return false;
    }
    toast("success", done);
    load();
    return true;
  }

  function resolve(d: Dispute, resolution: "release" | "refund" | "split") {
    const n = notes[d.id] ?? { note: "", pct: "" };
    if (!n.note.trim()) return toast("error", "Write a short reason both sides will see");
    if (resolution === "split" && !(Number(n.pct) >= 1 && Number(n.pct) <= 99)) return toast("error", "Give the creator's share, 1 to 99%");
    post(
      `/api/opportunity/admin/disputes/${d.id}`,
      { resolution, note: n.note.trim(), ...(resolution === "split" ? { creatorPct: Number(n.pct) } : {}) },
      "Dispute resolved",
    );
  }

  const counts = { disputes: data?.disputes.length ?? 0, held: data?.held.length ?? 0, flags: data?.flags.length ?? 0 };
  const list = data ? data[tab] : null;

  return (
    <div className="p-4 sm:p-6 max-w-4xl mx-auto">
      <h1 className="text-white text-2xl font-bold mb-1">Marketplace</h1>
      <p className="text-muted text-sm mb-4">
        Disputes keep the coins held until you decide. Held listings wait for a check before anyone sees them.
      </p>

      <div className="flex items-center gap-5 border-b border-border mb-4">
        {([["disputes", "Disputes"], ["held", "Held listings"], ["flags", "Fraud flags"]] as const).map(([key, label]) => (
          <button
            key={key}
            onClick={() => setTab(key)}
            className={cn("pb-2.5 text-sm font-semibold border-b-2 -mb-px", tab === key ? "text-white border-white" : "text-muted-2 border-transparent")}
          >
            {label} {data ? `(${counts[key]})` : ""}
          </button>
        ))}
      </div>

      {error ? (
        <ErrorState onRetry={load} />
      ) : list === null ? (
        Array.from({ length: 3 }).map((_, i) => <ListRowSkeleton key={i} />)
      ) : list.length === 0 ? (
        <EmptyState icon={Handshake} title="Nothing waiting" />
      ) : tab === "disputes" ? (
        <div className="flex flex-col gap-3">
          {data!.disputes.map((d) => (
            <div key={d.id} className="rounded-xl border border-border p-3.5">
              <div className="flex items-center justify-between mb-1">
                <span className="text-xs font-semibold uppercase text-warning">
                  {REASON[d.reason] ?? d.reason} · opened by the {d.openedBy}
                </span>
                <span className="text-[11px] text-muted-2">{formatTimeAgo(d.createdAt)}</span>
              </div>
              <p className="text-white text-sm font-semibold">
                {d.contractTitle} <span className="text-muted-2 font-normal">({d.contractCode})</span>
              </p>
              {d.milestone && (
                <p className="text-xs text-muted mt-1">
                  Milestone &ldquo;{d.milestone.title}&rdquo;: {d.milestone.coins} coins held
                  {d.milestone.submissionNote ? <> · delivered: {d.milestone.submissionNote}</> : " · nothing delivered"}
                  {d.milestone.submissionLink ? (
                    <>
                      {" "}
                      <a href={d.milestone.submissionLink} target="_blank" rel="noreferrer" className="text-fliq-cyan">link</a>
                    </>
                  ) : null}
                </p>
              )}
              <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-2">&ldquo;{d.details}&rdquo;</p>
              <div className="flex gap-2 mt-3 flex-wrap">
                <input
                  value={notes[d.id]?.note ?? ""}
                  onChange={(e) => setNotes({ ...notes, [d.id]: { pct: notes[d.id]?.pct ?? "", note: e.target.value } })}
                  placeholder="Reason both sides will see"
                  className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none flex-1 min-w-[200px]"
                />
                <input
                  value={notes[d.id]?.pct ?? ""}
                  onChange={(e) => setNotes({ ...notes, [d.id]: { note: notes[d.id]?.note ?? "", pct: e.target.value.replace(/\D/g, "") } })}
                  placeholder="Creator % (split)"
                  className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none w-32"
                />
              </div>
              <div className="flex items-center gap-4 mt-2">
                <button onClick={() => resolve(d, "release")} className="text-xs font-semibold text-success">Pay the creator</button>
                <button onClick={() => resolve(d, "refund")} className="text-xs font-semibold text-danger">Refund the client</button>
                <button onClick={() => resolve(d, "split")} className="text-xs font-semibold text-white">Split</button>
              </div>
            </div>
          ))}
        </div>
      ) : tab === "held" ? (
        <div className="flex flex-col gap-3">
          {data!.held.map((l) => (
            <div key={l.code} className="rounded-xl border border-border p-3.5">
              <p className="text-xs font-semibold uppercase text-warning">{l.holdReason ?? "On hold"}</p>
              <p className="text-white text-sm font-semibold mt-1">
                {l.kindLabel}: {l.title}{" "}
                {l.owner ? (
                  <Link href={`/profile/${l.owner.username}`} className="text-muted-2 font-normal">@{l.owner.username}</Link>
                ) : null}
              </p>
              <p className="text-xs text-muted mt-1 whitespace-pre-line">{l.description}</p>
              <p className="text-[11px] text-muted-2 mt-1">{l.budgetCoins > 0 ? `${l.budgetCoins} coins` : "Budget to agree"}</p>
              <div className="flex items-center gap-4 mt-3">
                <button onClick={() => post(`/api/opportunity/admin/listings/${l.code}`, { action: "approve" }, "Listing is live")} className="text-xs font-semibold text-white">It&apos;s fine, publish it</button>
                <button onClick={() => post(`/api/opportunity/admin/listings/${l.code}`, { action: "remove" }, "Listing removed")} className="text-xs font-semibold text-danger">Remove</button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="flex flex-col gap-3">
          {data!.flags.map((f) => (
            <div key={f.id} className="rounded-xl border border-border p-3.5">
              <div className="flex items-center justify-between mb-1">
                <span className="text-xs font-semibold uppercase text-warning">
                  {f.reason.replace(/_/g, " ")} · {f.targetType} · {f.source === "auto" ? "automatic" : "reported"}
                </span>
                <span className="text-[11px] text-muted-2">{formatTimeAgo(f.createdAt)}</span>
              </div>
              {f.detail && <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-1">&ldquo;{f.detail}&rdquo;</p>}
              <div className="flex items-center gap-4 mt-3">
                <button onClick={() => post(`/api/opportunity/admin/flags/${f.id}`, { status: "cleared" }, "Cleared")} className="text-xs font-semibold text-white">Clear</button>
                <button onClick={() => post(`/api/opportunity/admin/flags/${f.id}`, { status: "actioned" }, "Marked as handled")} className="text-xs font-semibold text-danger">Handled</button>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
