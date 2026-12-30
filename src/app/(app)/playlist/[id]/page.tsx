"use client";

import { useCallback, useEffect, useState, use as usePromise } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { ArrowDown, ArrowLeft, ArrowUp, Check, ListVideo, Pencil, Play, Plus, Trash2, X } from "lucide-react";
import { PageContainer } from "@/components/layout/PageContainer";
import { Button } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { ErrorState } from "@/components/ui/ErrorState";
import { Sheet } from "@/components/ui/Sheet";
import { VideoGridSkeleton } from "@/components/ui/Skeleton";
import { toast } from "@/store/toast";
import { formatCount } from "@/lib/utils";
import { type PlaylistBrief, playlistApi } from "@/lib/playlist-client";
import type { UserBrief, VideoDTO } from "@/types/models";

type Loaded = { playlist: PlaylistBrief & { user: UserBrief; isOwn: boolean }; videos: VideoDTO[] };

export default function PlaylistPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = usePromise(params);
  const router = useRouter();
  const [data, setData] = useState<Loaded | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const r = await playlistApi<Loaded>("GET", `/${encodeURIComponent(id)}`);
    if (r.data) setData(r.data);
    setError(r.error ?? null);
  }, [id]);
  useEffect(() => {
    void Promise.resolve().then(load);
  }, [load]);

  /** Shows the new order at once, and goes back to the saved one if it can't be saved. */
  async function setVideos(videos: VideoDTO[]) {
    setData((d) => d && { ...d, videos });
    setSaving(true);
    const r = await playlistApi("PATCH", `/${id}`, { videoIds: videos.map((v) => v.id) });
    setSaving(false);
    if (r.error) {
      toast("error", r.error);
      await load();
    }
    return !r.error;
  }

  async function rename() {
    const name = prompt("Playlist name", data?.playlist.name)?.trim();
    if (!name || name === data?.playlist.name) return;
    const r = await playlistApi("PATCH", `/${id}`, { name });
    if (r.error) toast("error", r.error);
    else await load();
  }

  async function remove() {
    if (!data || !confirm(`Delete "${data.playlist.name}"? The videos stay on your profile.`)) return;
    const r = await playlistApi("DELETE", `/${id}`);
    if (r.error) return toast("error", r.error);
    toast("success", "Playlist deleted");
    router.replace(`/profile/${data.playlist.user.username}`);
  }

  function move(from: number, to: number) {
    const videos = [...data!.videos];
    videos.splice(to, 0, ...videos.splice(from, 1));
    void setVideos(videos);
  }

  const isOwn = data?.playlist.isOwn ?? false;
  return (
    <PageContainer className="max-w-2xl mx-auto w-full safe-top">
      <div className="flex items-center gap-3 px-4 pt-5 pb-3">
        <button onClick={() => router.back()} className="text-white" aria-label="Back">
          <ArrowLeft size={22} />
        </button>
        <div className="min-w-0 flex-1">
          <h1 className="text-white font-semibold text-base truncate">{data?.playlist.name ?? "Playlist"}</h1>
          {data && (
            <p className="text-muted-2 text-xs">
              <Link href={`/profile/${data.playlist.user.username}`} className="hover:underline">
                @{data.playlist.user.username}
              </Link>{" "}
              · {data.videos.length} {data.videos.length === 1 ? "video" : "videos"}
            </p>
          )}
        </div>
        {isOwn && (
          <>
            <button onClick={rename} className="text-white p-1" aria-label="Rename playlist">
              <Pencil size={18} />
            </button>
            <button onClick={remove} className="text-danger p-1" aria-label="Delete playlist">
              <Trash2 size={18} />
            </button>
          </>
        )}
      </div>

      {error && !data ? (
        <ErrorState title="Couldn't open this playlist" description={error} onRetry={load} />
      ) : !data ? (
        <VideoGridSkeleton />
      ) : (
        <>
          {isOwn && (
            <div className="px-4 pb-3">
              <Button variant="secondary" fullWidth onClick={() => setAdding(true)}>
                <Plus size={16} /> Add videos
              </Button>
            </div>
          )}
          {data.videos.length === 0 && <EmptyState icon={ListVideo} title="No videos here yet" description={isOwn ? "Add your posted videos to this playlist." : undefined} />}
          <ol>
            {data.videos.map((v, i) => (
              <li key={v.id} className="flex items-center gap-2 px-4 py-2">
                <Link href={`/video/${v.id}?context=playlist&playlistId=${id}`} className="flex items-center gap-3 min-w-0 flex-1">
                  <span className="w-5 text-muted-2 text-sm shrink-0">{i + 1}</span>
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={v.thumbnailUrl} alt="" className="w-14 aspect-[9/16] rounded-lg object-cover bg-surface-2 shrink-0" />
                  <span className="min-w-0">
                    <span className="block text-white text-sm line-clamp-2">{v.caption || "No caption"}</span>
                    <span className="flex items-center gap-1 text-muted-2 text-xs mt-1">
                      <Play size={11} /> {formatCount(v.counts.views)}
                    </span>
                  </span>
                </Link>
                {isOwn && (
                  <span className="flex shrink-0 text-white">
                    <button disabled={saving || i === 0} onClick={() => move(i, i - 1)} aria-label="Move up" className="p-1.5 disabled:opacity-30">
                      <ArrowUp size={16} />
                    </button>
                    <button disabled={saving || i === data.videos.length - 1} onClick={() => move(i, i + 1)} aria-label="Move down" className="p-1.5 disabled:opacity-30">
                      <ArrowDown size={16} />
                    </button>
                    <button disabled={saving} onClick={() => setVideos(data.videos.filter((x) => x.id !== v.id))} aria-label="Take out of playlist" className="p-1.5 disabled:opacity-30">
                      <X size={16} />
                    </button>
                  </span>
                )}
              </li>
            ))}
          </ol>
          {adding && (
            <AddVideos
              username={data.playlist.user.username}
              inside={data.videos}
              onClose={() => setAdding(false)}
              onAdd={async (more) => {
                if (await setVideos([...data.videos, ...more])) setAdding(false);
              }}
            />
          )}
        </>
      )}
    </PageContainer>
  );
}

function AddVideos({ username, inside, onClose, onAdd }: { username: string; inside: VideoDTO[]; onClose: () => void; onAdd: (videos: VideoDTO[]) => Promise<void> }) {
  const [mine, setMine] = useState<VideoDTO[] | null>(null);
  const [picked, setPicked] = useState<VideoDTO[]>([]);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    fetch(`/api/users/${username}/videos?tab=videos`)
      .then((r) => r.json())
      .then((d) => setMine(d.videos ?? []))
      .catch(() => setMine([]));
  }, [username]);

  const choices = mine?.filter((v) => !inside.some((x) => x.id === v.id));
  return (
    <Sheet open onClose={onClose} title="Add videos" heightClass="h-[80vh]">
      {!choices ? (
        <p className="p-4 text-muted-2 text-sm">Loading...</p>
      ) : choices.length === 0 ? (
        <p className="p-4 text-muted-2 text-sm">All your posted videos are already in this playlist.</p>
      ) : (
        <>
          <div className="sticky top-0 z-10 p-3 bg-surface">
            <Button
              fullWidth
              loading={busy}
              disabled={picked.length === 0}
              onClick={async () => {
                setBusy(true);
                await onAdd(picked);
                setBusy(false);
              }}
            >
              Add {picked.length || ""}
            </Button>
          </div>
          <div className="grid grid-cols-3 gap-0.5">
            {choices.map((v) => {
              const on = picked.includes(v);
              return (
                <button
                  key={v.id}
                  aria-pressed={on}
                  aria-label={v.caption || "Video"}
                  onClick={() => setPicked(on ? picked.filter((x) => x !== v) : [...picked, v])}
                  className="relative aspect-[9/16] bg-surface-2"
                >
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={v.thumbnailUrl} alt="" className={`w-full h-full object-cover ${on ? "opacity-50" : ""}`} />
                  {on && (
                    <span className="absolute top-1.5 right-1.5 w-6 h-6 rounded-full bg-fliq-magenta flex items-center justify-center">
                      <Check size={14} className="text-white" />
                    </span>
                  )}
                </button>
              );
            })}
          </div>
        </>
      )}
    </Sheet>
  );
}
