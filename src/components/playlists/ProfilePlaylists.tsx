"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { ListVideo, Plus } from "lucide-react";
import { toast } from "@/store/toast";
import { type PlaylistBrief, playlistApi } from "@/lib/playlist-client";

const PILL = "shrink-0 px-3 py-1.5 rounded-full text-xs font-medium border flex items-center gap-1.5";

/** The playlists on a profile. The owner can make one here and fills it on its own page. */
export function ProfilePlaylists({ username, isOwn }: { username: string; isOwn: boolean }) {
  const router = useRouter();
  const [list, setList] = useState<PlaylistBrief[]>([]);
  const [name, setName] = useState<string | null>(null);

  useEffect(() => {
    let stale = false;
    playlistApi<{ playlists: PlaylistBrief[] }>("GET", `/u/${encodeURIComponent(username)}`).then((r) => {
      if (!stale) setList(r.data?.playlists ?? []);
    });
    return () => {
      stale = true;
    };
  }, [username]);

  async function create() {
    if (!name?.trim()) return setName(null);
    const r = await playlistApi<{ playlist: PlaylistBrief }>("POST", "", { name: name.trim() });
    if (r.data) router.push(`/playlist/${r.data.playlist.id}`);
    else toast("error", r.error);
  }

  if (!isOwn && list.length === 0) return null;
  return (
    <div data-testid="playlists" className="flex items-center gap-2 overflow-x-auto px-4 py-3 no-scrollbar">
      {list.map((p) => (
        <Link key={p.id} href={`/playlist/${p.id}`} className={`${PILL} border-border text-white`}>
          <ListVideo size={12} />
          {p.name} · {p.videoCount}
        </Link>
      ))}
      {isOwn &&
        (name === null ? (
          <button onClick={() => setName("")} className={`${PILL} border-dashed border-border-strong text-muted-2`}>
            <Plus size={12} /> New playlist
          </button>
        ) : (
          <form
            className="shrink-0 flex items-center gap-1.5"
            onSubmit={(e) => {
              e.preventDefault();
              void create();
            }}
          >
            <input
              autoFocus
              value={name}
              onChange={(e) => setName(e.target.value)}
              onKeyDown={(e) => e.key === "Escape" && setName(null)}
              placeholder="Playlist name"
              aria-label="Playlist name"
              maxLength={30}
              className="w-32 bg-surface-2 border border-border rounded-full px-3 py-1.5 text-xs text-white outline-none"
            />
            <button type="submit" className="text-xs font-semibold text-fliq-cyan px-1">
              Make
            </button>
          </form>
        ))}
    </div>
  );
}
