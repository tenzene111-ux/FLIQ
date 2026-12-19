"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { Copyright } from "lucide-react";
import { ErrorState } from "@/components/ui/ErrorState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { EmptyState } from "@/components/ui/EmptyState";
import { toast } from "@/store/toast";
import { cn, formatTimeAgo } from "@/lib/utils";

// FLIQ DNA copyright claims: the claimant's side, the creator's answer, and
// the team's decision. Upholding takes the video down; both people are told.

interface Person { username: string; displayName: string }
interface Claim {
  id: string;
  status: string;
  description: string;
  originalVideoId: string | null;
  originalUrl: string | null;
  counterText: string | null;
  counteredAt: string | null;
  resolution: string | null;
  createdAt: string;
  claimant: Person;
  video: { id: string; caption: string; thumbnailUrl: string; status: string; user: Person };
}

const TABS = [
  { key: "", label: "To decide" },
  { key: "upheld", label: "Upheld" },
  { key: "rejected", label: "Rejected" },
  { key: "withdrawn", label: "Withdrawn" },
] as const;

export default function AdminCopyrightPage() {
  const [tab, setTab] = useState<string>("");
  const [claims, setClaims] = useState<Claim[] | null>(null);
  const [error, setError] = useState(false);
  const [notes, setNotes] = useState<Record<string, string>>({});

  function load() {
    setError(false);
    setClaims(null);
    fetch(`/api/admin/dna/claims${tab ? `?status=${tab}` : ""}`)
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then((d) => setClaims(d.claims))
      .catch(() => setError(true));
  }

  useEffect(load, [tab]);

  async function decide(claim: Claim, decision: "upheld" | "rejected") {
    const res = await fetch(`/api/admin/dna/claims/${claim.id}/resolve`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ decision, note: notes[claim.id] || undefined }),
    });
    if (!res.ok) return toast("error", "Couldn't save the decision");
    toast("success", decision === "upheld" ? "Claim upheld, video taken down" : "Claim rejected");
    setClaims((prev) => prev?.filter((c) => c.id !== claim.id) ?? null);
  }

  return (
    <div className="p-4 sm:p-6 max-w-4xl mx-auto">
      <h1 className="text-white text-2xl font-bold mb-1">Copyright</h1>
      <p className="text-muted text-sm mb-4">Claims that a video copies someone&apos;s work. Read both sides, then decide.</p>

      <div className="flex items-center gap-5 border-b border-border mb-4">
        {TABS.map((t) => (
          <button
            key={t.key}
            onClick={() => setTab(t.key)}
            className={cn("pb-2.5 text-sm font-semibold border-b-2 -mb-px", tab === t.key ? "text-white border-white" : "text-muted-2 border-transparent")}
          >
            {t.label}
          </button>
        ))}
      </div>

      {error ? (
        <ErrorState onRetry={load} />
      ) : claims === null ? (
        Array.from({ length: 3 }).map((_, i) => <ListRowSkeleton key={i} />)
      ) : claims.length === 0 ? (
        <EmptyState icon={Copyright} title="No claims here" />
      ) : (
        <div className="flex flex-col gap-3">
          {claims.map((c) => (
            <div key={c.id} className="rounded-xl border border-border p-3.5">
              <div className="flex items-center justify-between mb-2">
                <span className={cn("text-xs font-semibold uppercase", c.status === "countered" ? "text-warning" : "text-fliq-cyan")}>
                  {c.status === "countered" ? "Creator answered" : c.status}
                </span>
                <span className="text-[11px] text-muted-2">{formatTimeAgo(c.createdAt)}</span>
              </div>
              <Link href={`/video/${c.video.id}`} className="flex items-center gap-2 bg-surface-2 rounded-lg p-2 w-fit mb-2">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={c.video.thumbnailUrl} alt="" className="w-8 h-10 rounded object-cover" />
                <span className="text-xs text-white truncate max-w-[260px]">
                  @{c.video.user.username}: {c.video.caption || "video"} {c.video.status === "removed" ? "(taken down)" : ""}
                </span>
              </Link>
              <p className="text-white text-sm">
                <span className="font-semibold">@{c.claimant.username}</span> says: {c.description}
              </p>
              <p className="text-xs text-muted mt-1">
                Original:{" "}
                {c.originalVideoId ? (
                  <Link href={`/video/${c.originalVideoId}`} className="text-fliq-cyan">their FLIQ video</Link>
                ) : c.originalUrl ? (
                  <a href={c.originalUrl} target="_blank" rel="noreferrer noopener" className="text-fliq-cyan break-all">{c.originalUrl}</a>
                ) : (
                  "not given"
                )}
              </p>
              {c.counterText && (
                <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-2">
                  @{c.video.user.username} answers: &ldquo;{c.counterText}&rdquo;
                </p>
              )}
              {c.resolution && <p className="text-xs text-muted mt-2">Team note: {c.resolution}</p>}
              {(c.status === "open" || c.status === "countered") && (
                <div className="flex items-center gap-3 mt-3 flex-wrap">
                  <input
                    value={notes[c.id] ?? ""}
                    onChange={(e) => setNotes((n) => ({ ...n, [c.id]: e.target.value }))}
                    placeholder="Note for the record (optional)"
                    className="flex-1 min-w-[200px] bg-surface-2 rounded-lg px-3 py-1.5 text-xs text-white outline-none"
                  />
                  <button onClick={() => decide(c, "upheld")} className="text-xs font-semibold text-danger">
                    Uphold and take down
                  </button>
                  <button onClick={() => decide(c, "rejected")} className="text-xs font-semibold text-white">
                    Reject
                  </button>
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
