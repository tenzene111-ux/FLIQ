"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { CheckCircle2, Eye } from "lucide-react";
import { ErrorState } from "@/components/ui/ErrorState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { EmptyState } from "@/components/ui/EmptyState";
import { Flag } from "lucide-react";
import { toast } from "@/store/toast";
import { cn, formatTimeAgo } from "@/lib/utils";

interface AdminReport {
  id: string;
  targetType: string;
  reason: string;
  details: string | null;
  status: string;
  createdAt: string;
  reporter: { username: string; displayName: string; avatarUrl: string | null } | null;
  reportedUser: { username: string; displayName: string; avatarUrl: string | null } | null;
  video: { id: string; caption: string; thumbnailUrl: string; status: string } | null;
  comment: { id: string; text: string; isHidden: boolean; isDeleted: boolean } | null;
  message: { id: string; text: string | null } | null;
  severity: number;
  autoAction: string | null;
  reportIds: string[];
  reportCount: number;
  reasons: string[];
  auto: boolean;
}

const TABS = ["pending", "reviewing", "resolved"] as const;

export default function AdminReportsPage() {
  const [tab, setTab] = useState<(typeof TABS)[number]>("pending");
  const [reports, setReports] = useState<AdminReport[] | null>(null);
  const [error, setError] = useState(false);

  function load() {
    setError(false);
    fetch(`/api/admin/reports?status=${tab}`)
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then((d) => setReports(d.reports))
      .catch(() => setError(true));
  }

  useEffect(load, [tab]);

  async function updateStatus(report: AdminReport, status: string) {
    const res = await fetch(`/api/admin/reports/${report.id}/resolve`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ status, alsoIds: report.reportIds.filter((id) => id !== report.id) }),
    });
    if (res.ok) {
      setReports((prev) => prev?.filter((r) => r.id !== report.id) ?? null);
      toast("success", `Marked ${status}`);
    } else {
      toast("error", "Couldn't update report");
    }
  }

  async function moderate(report: AdminReport, kind: "video" | "comment", action: "remove" | "restore" | "hide") {
    const id = kind === "video" ? report.video?.id : report.comment?.id;
    if (!id) return;
    const res = await fetch(`/api/admin/${kind === "video" ? "videos" : "comments"}/${id}/action`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action }),
    });
    if (!res.ok) return toast("error", "Couldn't update");
    toast("success", action === "restore" ? "Restored" : kind === "video" ? "Video removed" : "Comment hidden");
    await updateStatus(report, "resolved");
  }

  return (
    <div className="p-4 sm:p-6 max-w-4xl mx-auto">
      <h1 className="text-white text-2xl font-bold mb-1">Reports</h1>
      <p className="text-muted text-sm mb-4">Review flagged content and take action.</p>

      <div className="flex items-center gap-5 border-b border-border mb-4">
        {TABS.map((t) => (
          <button
            key={t}
            onClick={() => setTab(t)}
            className={cn("pb-2.5 text-sm font-semibold capitalize border-b-2 -mb-px", tab === t ? "text-white border-white" : "text-muted-2 border-transparent")}
          >
            {t}
          </button>
        ))}
      </div>

      {error ? (
        <ErrorState onRetry={load} />
      ) : reports === null ? (
        Array.from({ length: 4 }).map((_, i) => <ListRowSkeleton key={i} />)
      ) : reports.length === 0 ? (
        <EmptyState icon={Flag} title={`No ${tab} reports`} />
      ) : (
        <div className="flex flex-col gap-3">
          {reports.map((r) => (
            <div key={r.id} className="rounded-xl border border-border p-3.5">
              <div className="flex items-center justify-between mb-2">
                <span className="flex items-center gap-2 flex-wrap">
                  <span className={cn("text-xs font-semibold uppercase", r.severity >= 3 ? "text-danger" : "text-warning")}>{r.reasons.join(" · ")}</span>
                  {r.reportCount > 1 && <span className="text-[10px] font-bold bg-white/10 text-white px-1.5 py-0.5 rounded">{r.reportCount} reports</span>}
                  {r.auto && <span className="text-[10px] font-bold bg-fliq-magenta/20 text-fliq-magenta px-1.5 py-0.5 rounded">Auto-detected</span>}
                  {r.autoAction === "hidden" && <span className="text-[10px] font-bold bg-danger/20 text-danger px-1.5 py-0.5 rounded">Hidden until reviewed</span>}
                </span>
                <span className="text-[11px] text-muted-2">{formatTimeAgo(r.createdAt)}</span>
              </div>
              <p className="text-white text-sm mb-1">
                {r.reporter ? (
                  <>
                    Reported by <span className="font-semibold">@{r.reporter.username}</span>
                  </>
                ) : (
                  "Flagged by safety checks"
                )}{" "}
                · target: {r.targetType}
                {r.reportedUser && (
                  <>
                    {" "}
                    → <Link href={`/profile/${r.reportedUser.username}`} className="text-fliq-cyan">@{r.reportedUser.username}</Link>
                  </>
                )}
              </p>
              {r.video && (
                <Link href={`/video/${r.video.id}`} className="flex items-center gap-2 mt-2 bg-surface-2 rounded-lg p-2 w-fit">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={r.video.thumbnailUrl} alt="" className="w-8 h-10 rounded object-cover" />
                  <span className="text-xs text-white truncate max-w-[200px]">{r.video.caption || "View video"}</span>
                </Link>
              )}
              {r.comment && <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-2">&ldquo;{r.comment.text}&rdquo;</p>}
              {r.message?.text && <p className="text-xs text-muted bg-surface-2 rounded-lg p-2 mt-2">DM: &ldquo;{r.message.text}&rdquo;</p>}
              {r.details && <p className="text-xs text-muted mt-2">{r.details}</p>}

              <div className="flex items-center gap-3 mt-3 flex-wrap">
                {r.video &&
                  (r.video.status === "removed" ? (
                    <button onClick={() => moderate(r, "video", "restore")} className="text-xs font-semibold text-white">
                      Restore video
                    </button>
                  ) : (
                    <button onClick={() => moderate(r, "video", "remove")} className="text-xs font-semibold text-danger">
                      Remove video
                    </button>
                  ))}
                {r.comment &&
                  !r.comment.isDeleted &&
                  (r.comment.isHidden ? (
                    <button onClick={() => moderate(r, "comment", "restore")} className="text-xs font-semibold text-white">
                      Restore comment
                    </button>
                  ) : (
                    <button onClick={() => moderate(r, "comment", "hide")} className="text-xs font-semibold text-danger">
                      Hide comment
                    </button>
                  ))}
                {tab !== "reviewing" && (
                  <button onClick={() => updateStatus(r, "reviewing")} className="flex items-center gap-1 text-xs font-semibold text-fliq-cyan">
                    <Eye size={13} /> Mark reviewing
                  </button>
                )}
                {tab !== "resolved" && (
                  <button onClick={() => updateStatus(r, "resolved")} className="flex items-center gap-1 text-xs font-semibold text-success">
                    <CheckCircle2 size={13} /> {r.video?.status === "removed" || r.comment?.isHidden ? "Keep removed" : "No action needed"}
                  </button>
                )}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
