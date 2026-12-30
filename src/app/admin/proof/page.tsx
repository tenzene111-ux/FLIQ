"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { BadgeCheck } from "lucide-react";
import { ErrorState } from "@/components/ui/ErrorState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { EmptyState } from "@/components/ui/EmptyState";
import { toast } from "@/store/toast";
import { cn, formatTimeAgo } from "@/lib/utils";

// FLIQ PROOF for the team: credentials a fraud rule or people's reports put
// on hold, and achievements the team gives out.

interface Person { username: string; displayName: string }
interface Flag {
  id: string;
  reason: string;
  detail: string | null;
  status: string;
  reporter: Person | null;
  createdAt: string;
  holder: Person;
  credential: { id: string; kind: string; title: string; detail: string | null; code: string; statusText: string; vouchedBy: { user: Person }[] };
}

const REASON: Record<string, string> = {
  reciprocal: "Vouched for each other",
  report: "Reported",
};

export default function AdminProofPage() {
  const [tab, setTab] = useState<"" | "closed">("");
  const [flags, setFlags] = useState<Flag[] | null>(null);
  const [error, setError] = useState(false);
  const [award, setAward] = useState({ username: "", title: "", detail: "", days: "" });
  const [saving, setSaving] = useState(false);

  function load() {
    setError(false);
    setFlags(null);
    fetch(`/api/proof/admin/flags${tab ? "/closed" : ""}`)
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then((d) => setFlags(d.flags))
      .catch(() => setError(true));
  }

  useEffect(load, [tab]);

  async function decide(f: Flag, decision: "cleared" | "upheld") {
    const res = await fetch(`/api/proof/admin/flags/${f.id}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ decision }),
    });
    if (!res.ok) return toast("error", "Couldn't save the decision");
    toast("success", decision === "upheld" ? "Credential revoked" : "Cleared");
    setFlags((prev) => prev?.filter((x) => (decision === "upheld" ? x.credential.id !== f.credential.id : x.id !== f.id)) ?? null);
  }

  async function give(e: React.FormEvent) {
    e.preventDefault();
    setSaving(true);
    const res = await fetch("/api/proof/admin/achievements", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        username: award.username,
        title: award.title,
        detail: award.detail || undefined,
        expiresInDays: award.days ? Number(award.days) : null,
      }),
    });
    setSaving(false);
    const d = await res.json().catch(() => ({}));
    if (!res.ok) return toast("error", d.error ?? "Couldn't give it");
    toast("success", `Given to @${award.username}`);
    setAward({ username: "", title: "", detail: "", days: "" });
  }

  return (
    <div className="p-4 sm:p-6 max-w-4xl mx-auto">
      <h1 className="text-white text-2xl font-bold mb-1">Proof</h1>
      <p className="text-muted text-sm mb-4">Credentials on hold after a fraud rule or reports. Clear them, or revoke them.</p>

      <form onSubmit={give} className="rounded-xl border border-border p-3.5 mb-6 flex flex-col gap-2">
        <p className="text-white text-sm font-semibold">Give an achievement</p>
        <div className="flex gap-2 flex-wrap">
          <input value={award.username} onChange={(e) => setAward({ ...award, username: e.target.value })} placeholder="username" className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none w-36" />
          <input value={award.title} onChange={(e) => setAward({ ...award, title: e.target.value })} placeholder="Title, e.g. FLIQ Partner" className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none flex-1 min-w-[160px]" />
          <input value={award.days} onChange={(e) => setAward({ ...award, days: e.target.value.replace(/\D/g, "") })} placeholder="Expires in days (optional)" className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none w-44" />
        </div>
        <input value={award.detail} onChange={(e) => setAward({ ...award, detail: e.target.value })} placeholder="What it's for (optional)" className="bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none" />
        <button disabled={saving || !award.username || award.title.length < 2} className="self-start text-xs font-semibold text-fliq-cyan disabled:opacity-40">
          Give it
        </button>
      </form>

      <div className="flex items-center gap-5 border-b border-border mb-4">
        {([["", "On hold"], ["closed", "Decided"]] as const).map(([key, label]) => (
          <button
            key={key}
            onClick={() => setTab(key)}
            className={cn("pb-2.5 text-sm font-semibold border-b-2 -mb-px", tab === key ? "text-white border-white" : "text-muted-2 border-transparent")}
          >
            {label}
          </button>
        ))}
      </div>

      {error ? (
        <ErrorState onRetry={load} />
      ) : flags === null ? (
        Array.from({ length: 3 }).map((_, i) => <ListRowSkeleton key={i} />)
      ) : flags.length === 0 ? (
        <EmptyState icon={BadgeCheck} title="Nothing here" />
      ) : (
        <div className="flex flex-col gap-3">
          {flags.map((f) => (
            <div key={f.id} className="rounded-xl border border-border p-3.5">
              <div className="flex items-center justify-between mb-1">
                <span className="text-xs font-semibold uppercase text-warning">{REASON[f.reason] ?? f.reason}</span>
                <span className="text-[11px] text-muted-2">{formatTimeAgo(f.createdAt)}</span>
              </div>
              <p className="text-white text-sm">
                <Link href={`/profile/${f.holder.username}`} className="font-semibold">@{f.holder.username}</Link>: {f.credential.title}{" "}
                <span className="text-muted-2">({f.credential.kind}, {f.credential.statusText})</span>
              </p>
              {f.credential.vouchedBy.length > 0 && (
                <p className="text-xs text-muted mt-1">Vouched by {f.credential.vouchedBy.map((v) => `@${v.user.username}`).join(", ")}</p>
              )}
              {f.detail && (
                <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-2">
                  {f.reporter ? <>@{f.reporter.username}: </> : null}&ldquo;{f.detail}&rdquo;
                </p>
              )}
              <p className="text-[11px] text-muted-2 mt-1">
                <Link href={`/proof/v/${f.credential.code}`} className="text-fliq-cyan">Check page</Link>
              </p>
              {f.status === "open" && (
                <div className="flex items-center gap-4 mt-3">
                  <button onClick={() => decide(f, "upheld")} className="text-xs font-semibold text-danger">Revoke</button>
                  <button onClick={() => decide(f, "cleared")} className="text-xs font-semibold text-white">It&apos;s fine, clear it</button>
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
