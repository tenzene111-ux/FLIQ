"use client";

import { useCallback, useEffect, useState } from "react";
import { CalendarClock } from "lucide-react";
import { Button } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { toast } from "@/store/toast";
import { scheduleLimits, scheduleProblem, toLocalInput } from "@/lib/schedule-time";
import type { VideoDTO } from "@/types/models";

/** My posts that are waiting to go out: change the time, post now, or delete. */
export function ScheduledPosts() {
  const [posts, setPosts] = useState<VideoDTO[] | null>(null);
  const [editing, setEditing] = useState<{ id: string; at: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(
    () =>
      fetch("/api/scheduled-posts")
        .then((r) => r.json())
        .then((d) => setPosts(d.videos ?? []))
        .catch(() => setPosts([])),
    []
  );
  useEffect(() => {
    void load();
  }, [load]);

  async function run(method: string, url: string, done: string, body?: unknown) {
    setBusy(true);
    const res = await fetch(url, {
      method,
      headers: body ? { "Content-Type": "application/json" } : undefined,
      body: body ? JSON.stringify(body) : undefined,
    }).catch(() => null);
    const data = await res?.json().catch(() => null);
    setBusy(false);
    if (res?.ok) {
      toast("success", done);
      setEditing(null);
    } else toast("error", data?.error || "Something went wrong. Try again.");
    await load();
  }

  if (posts === null) return <p className="p-6 text-center text-muted-2 text-sm">Loading...</p>;
  if (posts.length === 0) return <EmptyState icon={CalendarClock} title="No scheduled posts" description="Choose Schedule when you post, and it waits here until its time." />;
  return (
    <ul data-testid="scheduled-posts" className="divide-y divide-border">
      {posts.map((v) => (
        <li key={v.id} className="flex gap-3 px-4 py-3">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={v.thumbnailUrl} alt="" className="w-16 aspect-[9/16] rounded-lg object-cover bg-surface-2 shrink-0" />
          <div className="min-w-0 flex-1">
            <p className="text-white text-sm line-clamp-2">{v.caption || "No caption"}</p>
            {v.scheduledFor && (
              <p className="text-fliq-cyan text-xs mt-1">
                {new Date(v.scheduledFor).toLocaleString(undefined, { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" })}
              </p>
            )}
            {editing?.id === v.id ? (
              <div className="flex flex-wrap gap-2 mt-2">
                <input
                  type="datetime-local"
                  aria-label="New time"
                  value={editing.at}
                  {...scheduleLimits()}
                  onChange={(e) => setEditing({ id: v.id, at: e.target.value })}
                  className="bg-surface-2 border border-border rounded-lg px-2 py-1 text-xs text-white [color-scheme:dark]"
                />
                <Button
                  size="sm"
                  disabled={busy}
                  onClick={() => {
                    const problem = scheduleProblem(editing.at);
                    if (problem) return toast("error", problem);
                    void run("PATCH", `/api/scheduled-posts/${v.id}`, "Time changed", { scheduledFor: new Date(editing.at).toISOString() });
                  }}
                >
                  Save
                </Button>
                <Button size="sm" variant="ghost" onClick={() => setEditing(null)}>
                  Cancel
                </Button>
              </div>
            ) : (
              <div className="flex flex-wrap gap-2 mt-2">
                <Button size="sm" variant="secondary" disabled={busy} onClick={() => setEditing({ id: v.id, at: v.scheduledFor ? toLocalInput(new Date(v.scheduledFor)) : "" })}>
                  Change time
                </Button>
                <Button size="sm" variant="secondary" disabled={busy} onClick={() => run("POST", `/api/scheduled-posts/${v.id}/publish`, "Posted to Fliq!")}>
                  Post now
                </Button>
                <Button
                  size="sm"
                  variant="ghost"
                  className="text-danger"
                  disabled={busy}
                  onClick={() => confirm("Delete this scheduled post? This can't be undone.") && run("DELETE", `/api/videos/${v.id}`, "Deleted")}
                >
                  Delete
                </Button>
              </div>
            )}
          </div>
        </li>
      ))}
    </ul>
  );
}
