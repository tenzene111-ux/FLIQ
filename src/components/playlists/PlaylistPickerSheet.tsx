"use client";

import { useEffect, useState } from "react";
import { Check, ListVideo, Plus } from "lucide-react";
import { Sheet } from "@/components/ui/Sheet";
import { Input } from "@/components/ui/Input";
import { Button } from "@/components/ui/Button";
import { toast } from "@/store/toast";
import { type PlaylistBrief, playlistApi } from "@/lib/playlist-client";

type Current = { id: string; name: string } | null;

/** Puts one of my videos in a playlist, or takes it out. A video is in one playlist at most. */
export function PlaylistPickerSheet({
  open,
  onClose,
  username,
  videoId,
  current,
  onChange,
}: {
  open: boolean;
  onClose: () => void;
  username: string;
  videoId: string;
  current: Current;
  onChange: (playlist: Current) => void;
}) {
  const [list, setList] = useState<PlaylistBrief[] | null>(null);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!open) return;
    let stale = false;
    playlistApi<{ playlists: PlaylistBrief[] }>("GET", `/u/${encodeURIComponent(username)}`).then((r) => {
      if (stale) return;
      setList(r.data?.playlists ?? []);
      if (r.error) toast("error", r.error);
    });
    return () => {
      stale = true;
    };
  }, [open, username]);

  async function move(to: Current) {
    setBusy(true);
    const r = await playlistApi<{ playlist: Current }>("POST", `/video/${videoId}`, { playlistId: to?.id ?? null });
    setBusy(false);
    if (r.error) return toast("error", r.error);
    onChange(to);
    toast("success", to ? `Added to ${to.name}` : "Removed from the playlist");
    onClose();
  }

  async function create() {
    if (!name.trim()) return;
    setBusy(true);
    const r = await playlistApi<{ playlist: PlaylistBrief }>("POST", "", { name: name.trim(), videoIds: [videoId] });
    setBusy(false);
    if (!r.data) return toast("error", r.error ?? "Couldn't make the playlist");
    onChange({ id: r.data.playlist.id, name: r.data.playlist.name });
    toast("success", `Added to ${r.data.playlist.name}`);
    setName("");
    onClose();
  }

  return (
    <Sheet open={open} onClose={onClose} title="Add to playlist" heightClass="max-h-[70vh]">
      <form
        className="px-4 flex gap-2 py-3"
        onSubmit={(e) => {
          e.preventDefault();
          void create();
        }}
      >
        <Input value={name} onChange={(e) => setName(e.target.value)} placeholder="New playlist name" maxLength={30} aria-label="New playlist name" />
        <Button size="sm" type="submit" disabled={busy || !name.trim()} aria-label="Make playlist">
          <Plus size={16} />
        </Button>
      </form>
      {list === null ? (
        <p className="px-4 pb-4 text-muted-2 text-sm">Loading...</p>
      ) : (
        list.map((p) => (
          <button
            key={p.id}
            disabled={busy}
            onClick={() => move(p.id === current?.id ? null : { id: p.id, name: p.name })}
            className="w-full flex items-center gap-3 px-4 py-3 hover:bg-white/5 text-left"
          >
            <ListVideo size={18} className="text-muted-2 shrink-0" />
            <span className="min-w-0 flex-1">
              <span className="block text-white text-sm font-medium truncate">{p.name}</span>
              <span className="block text-muted-2 text-xs">
                {p.videoCount} {p.videoCount === 1 ? "video" : "videos"}
              </span>
            </span>
            {p.id === current?.id && <Check size={18} className="text-fliq-cyan shrink-0" aria-label="In this playlist" />}
          </button>
        ))
      )}
    </Sheet>
  );
}
