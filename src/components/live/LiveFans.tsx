"use client";

import { useCallback, useEffect, useState } from "react";
import { Flag, Heart, Trophy } from "lucide-react";
import { Avatar } from "@/components/ui/Avatar";
import { Button } from "@/components/ui/Button";
import { Sheet } from "@/components/ui/Sheet";
import { toast } from "@/store/toast";
import { cn } from "@/lib/utils";
import { CoinAmount } from "./GiftFx";
import { type Goal, LiveGoalEditor } from "./LiveGoalEditor";

// The LIVE goal, the gift ranking and the host's Fan Club on the website.
// Club settings are in the phone app.

interface Person {
  id: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
}
interface GiftBrief {
  id: string;
  name: string;
  emoji: string;
  coinCost: number;
}
interface Room {
  goal: Goal | null;
  topGifters: { user: Person; coins: number }[];
  fanClub: { name: string; me: { level: number; paused: boolean } | null } | null;
}
interface Ranking {
  top: { user: Person; coins: number }[];
  me: { rank: number | null; coins: number; toNext: number | null };
}
interface Club {
  club: { name: string; memberCount: number };
  followStatus: "none" | "pending" | "accepted";
  joinGift: GiftBrief | null;
  rules: { watchPoints: number; watchMinutesPerDay: number; chatPoints: number; chatsPerDay: number; giftPointsPerCoin: number; pauseAfterDays: number };
  me: { level: number; points: number; nextLevelPoints: number | null; paused: boolean } | null;
  members: { user: Person; level: number; points: number; paused: boolean }[];
}

const LEVEL_COLORS = ["bg-pink-600", "bg-violet-600", "bg-blue-600", "bg-orange-700", "bg-yellow-700"];

export function FanBadge({ level, name, paused = false }: { level: number; name?: string; paused?: boolean }) {
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full px-1.5 py-0.5 text-[10px] font-bold leading-none text-white align-middle",
        paused ? "bg-white/25" : LEVEL_COLORS[Math.min(Math.floor((level - 1) / 10), LEVEL_COLORS.length - 1)]
      )}
    >
      <Heart size={9} fill="currentColor" aria-hidden /> {level}
      {name && <span>{name}</span>}
    </span>
  );
}

const PILL = "shrink-0 bg-black/50 rounded-full px-3 py-1.5 min-h-8 flex items-center gap-1.5 text-white text-xs font-semibold";

async function getJson<T>(url: string): Promise<T | null> {
  const res = await fetch(url).catch(() => null);
  return res?.ok ? ((await res.json().catch(() => null)) as T | null) : null;
}

export function LiveFans({
  liveId,
  host,
  isHost,
  giftsEnabled,
  onOpenGifts,
  onFollowed,
}: {
  liveId: string;
  host: Person;
  isHost: boolean;
  giftsEnabled: boolean;
  onOpenGifts: () => void;
  onFollowed: (status: "none" | "pending" | "accepted") => void;
}) {
  const [room, setRoom] = useState<Room | null>(null);
  const [open, setOpen] = useState<"goal" | "ranking" | "club" | null>(null);
  const [busy, setBusy] = useState(false);
  const close = () => setOpen(null);

  const refresh = useCallback(async () => {
    const next = await getJson<Room>(`/api/live/${liveId}/stage`);
    if (next) setRoom(next);
  }, [liveId]);

  useEffect(() => {
    const first = setTimeout(refresh, 0);
    const poll = setInterval(refresh, 5000);
    return () => {
      clearTimeout(first);
      clearInterval(poll);
    };
  }, [refresh]);

  async function sendGift(gift: GiftBrief) {
    setBusy(true);
    const res = await fetch(`/api/live/${liveId}/gifts`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ giftId: gift.id, quantity: 1, requestId: crypto.randomUUID() }),
    }).catch(() => null);
    const data = await res?.json().catch(() => null);
    setBusy(false);
    if (!res?.ok) toast("error", data?.error || "Couldn't send gift");
    else void refresh();
    return Boolean(res?.ok);
  }

  const { goal, topGifters = [], fanClub } = room ?? { goal: null, fanClub: null };
  if (!room) return null;
  return (
    <>
      {fanClub && !isHost && (giftsEnabled || fanClub.me) && (
        <button data-testid="fan-club" onClick={() => setOpen("club")} className={PILL} aria-label={fanClub.me ? `${fanClub.name}, level ${fanClub.me.level}` : "Join the Fan Club"}>
          {fanClub.me ? (
            <FanBadge level={fanClub.me.level} name={fanClub.name} paused={fanClub.me.paused} />
          ) : (
            <>
              <Heart size={13} className="text-pink-500" fill="currentColor" /> Join club
            </>
          )}
        </button>
      )}
      {goal && (
        <button data-testid="live-goal" onClick={() => setOpen("goal")} className={PILL} aria-label="LIVE goal">
          <Flag size={13} className="text-amber-300" />
          {goal.reached ? "Goal reached!" : goal.items.map((i) => `${i.gift.emoji} ${i.count}/${i.target}`).join("  ")}
        </button>
      )}
      {!goal && isHost && giftsEnabled && (
        <button data-testid="set-goal" onClick={() => setOpen("goal")} className={PILL}>
          <Flag size={13} className="text-amber-300" /> Set a goal
        </button>
      )}
      {topGifters.length > 0 && (
        <button data-testid="gift-ranking" onClick={() => setOpen("ranking")} className={PILL} aria-label="Gift ranking">
          <Trophy size={13} className="text-amber-300" />
          {topGifters.map((g) => (
            <Avatar key={g.user.id} src={g.user.avatarUrl} alt={g.user.displayName} size="xs" />
          ))}
        </button>
      )}

      <Sheet open={open === "goal" && isHost} onClose={close} title="LIVE goal" heightClass="max-h-[80vh]">
        <LiveGoalEditor
          liveId={liveId}
          goal={goal}
          onDone={() => {
            close();
            void refresh();
          }}
        />
      </Sheet>

      <Sheet open={open === "goal" && !isHost && Boolean(goal)} onClose={close} title="LIVE goal">
        <div className="px-4 pt-3 pb-5 text-white">
          {goal?.description && <p className="text-sm text-center mb-3">{goal.description}</p>}
          {goal?.items.map((i) => (
            <div key={i.gift.id} className="flex items-center gap-3 py-2">
              <span className="text-3xl">{i.gift.emoji}</span>
              <div className="flex-1 min-w-0">
                <div className="flex items-center gap-2 text-sm">
                  <span className="font-semibold truncate">{i.gift.name}</span>
                  <CoinAmount coins={i.gift.coinCost} className="text-xs" />
                  <span className="ml-auto text-xs">
                    {i.count}/{i.target}
                  </span>
                </div>
                <div className="h-1.5 rounded-full bg-white/15 mt-1.5 overflow-hidden">
                  <div className="h-full bg-pink-500" style={{ width: `${Math.min(100, (i.count / i.target) * 100)}%` }} />
                </div>
              </div>
              {giftsEnabled && (
                <Button size="sm" disabled={busy} onClick={() => sendGift(i.gift)}>
                  Send
                </Button>
              )}
            </div>
          ))}
        </div>
      </Sheet>

      <Sheet open={open === "ranking"} onClose={close} title="Gift ranking" heightClass="h-[60vh]">
        {open === "ranking" && (
          <RankingList
            liveId={liveId}
            onSendGift={
              isHost || !giftsEnabled
                ? null
                : () => {
                    close();
                    onOpenGifts();
                  }
            }
          />
        )}
      </Sheet>

      <Sheet open={open === "club"} onClose={close} title={fanClub?.name ?? "Fan Club"} heightClass="h-[60vh]">
        {open === "club" && <ClubView host={host} canJoin={giftsEnabled} busy={busy} sendGift={sendGift} onFollowed={onFollowed} />}
      </Sheet>
    </>
  );
}

function RankingList({ liveId, onSendGift }: { liveId: string; onSendGift: (() => void) | null }) {
  const [period, setPeriod] = useState<"live" | "week">("live");
  const [loaded, setLoaded] = useState<{ period: string; ranking: Ranking | null } | null>(null);
  useEffect(() => {
    let stale = false;
    getJson<Ranking>(`/api/live/${liveId}/ranking?period=${period}`).then((ranking) => {
      if (!stale) setLoaded({ period, ranking });
    });
    return () => {
      stale = true;
    };
  }, [liveId, period]);
  const ranking = loaded?.period === period ? loaded.ranking : undefined;
  return (
    <div className="px-4 pt-3 pb-4 text-white">
      <div className="flex gap-2 mb-2">
        {(["live", "week"] as const).map((p) => (
          <button key={p} aria-pressed={period === p} onClick={() => setPeriod(p)} className={cn("px-3 py-1.5 rounded-full text-xs font-semibold", period === p ? "bg-white text-black" : "bg-white/10")}>
            {p === "live" ? "This LIVE" : "Last 7 days"}
          </button>
        ))}
      </div>
      {ranking === undefined ? (
        <p className="text-sm text-muted-2 py-6 text-center">Loading...</p>
      ) : ranking === null ? (
        <p className="text-sm text-muted-2 py-6 text-center">Couldn&apos;t load the ranking.</p>
      ) : (
        <>
          {onSendGift && (
            <div className="flex items-center gap-3 bg-white/10 rounded-xl px-3 py-2 my-2">
              <div className="flex-1 min-w-0">
                <p className="text-sm font-semibold">{ranking.me.rank ? `You · #${ranking.me.rank}` : "Not ranked yet"}</p>
                <p className="text-xs text-muted-2">
                  {ranking.me.rank === 1
                    ? "You're number 1"
                    : ranking.me.toNext === null
                      ? "Send a gift to be the first"
                      : `${ranking.me.toNext.toLocaleString("en-US")} coins to ${ranking.me.rank ? "move up" : "get on the list"}`}
                </p>
              </div>
              <Button size="sm" onClick={onSendGift}>
                Send a gift
              </Button>
            </div>
          )}
          {ranking.top.length === 0 && <p className="text-sm text-muted-2 py-6 text-center">No gifts yet.</p>}
          {ranking.top.map((g, i) => (
            <div key={g.user.id} className="flex items-center gap-3 py-2">
              <span className="w-5 text-sm font-semibold">{i + 1}</span>
              <Avatar src={g.user.avatarUrl} alt={g.user.displayName} size="sm" />
              <span className="flex-1 min-w-0 truncate text-sm">@{g.user.username}</span>
              <CoinAmount coins={g.coins} className="text-sm" />
            </div>
          ))}
        </>
      )}
    </div>
  );
}

function ClubView({
  host,
  canJoin,
  busy,
  sendGift,
  onFollowed,
}: {
  host: Person;
  canJoin: boolean;
  busy: boolean;
  sendGift: (gift: GiftBrief) => Promise<boolean>;
  onFollowed: (status: "none" | "pending" | "accepted") => void;
}) {
  const [club, setClub] = useState<Club | null | undefined>(undefined);
  const load = useCallback(() => getJson<Club>(`/api/fan-club/u/${encodeURIComponent(host.username)}`).then(setClub), [host.username]);
  useEffect(() => {
    void load();
  }, [load]);

  async function join(c: Club) {
    // The gift is what joins, so without the coins nothing happens.
    if (!c.joinGift || !(await sendGift(c.joinGift))) return;
    if (c.followStatus === "none") {
      const res = await fetch(`/api/users/${host.username}/follow`, { method: "POST" }).catch(() => null);
      const data = await res?.json().catch(() => null);
      if (data?.status) onFollowed(data.status);
    }
    await load();
  }

  if (club === undefined) return <p className="text-sm text-muted-2 py-6 text-center">Loading...</p>;
  if (club === null) return <p className="text-sm text-muted-2 py-6 text-center">This Fan Club isn&apos;t available.</p>;
  const { me, rules, joinGift } = club;
  return (
    <div className="px-4 pt-3 pb-5 text-white">
      <p className="text-xs text-muted-2">
        @{host.username} · {club.club.memberCount} {club.club.memberCount === 1 ? "member" : "members"}
      </p>
      {me ? (
        <div className="flex items-center gap-2 mt-3">
          <FanBadge level={me.level} name={club.club.name} paused={me.paused} />
          <span className="text-xs text-muted-2 ml-auto">
            {me.points.toLocaleString("en-US")}
            {me.nextLevelPoints ? ` / ${me.nextLevelPoints.toLocaleString("en-US")}` : ""} points
          </span>
        </div>
      ) : (
        joinGift &&
        canJoin && (
          <Button fullWidth className="mt-3" loading={busy} onClick={() => join(club)}>
            {club.followStatus === "none" ? "Follow and join" : `Send ${joinGift.emoji} ${joinGift.name} to join`} · {joinGift.coinCost} {joinGift.coinCost === 1 ? "coin" : "coins"}
          </Button>
        )
      )}
      <h3 className="text-sm font-semibold mt-5 mb-1">Earn points</h3>
      <ul className="text-sm flex flex-col gap-1">
        <li>Watch a minute of LIVE: +{rules.watchPoints} (up to {rules.watchMinutesPerDay} a day)</li>
        <li>Comment: +{rules.chatPoints} (up to {rules.chatsPerDay} a day)</li>
        <li>Send a gift: +{rules.giftPointsPerCoin} per coin</li>
      </ul>
      <p className="text-xs text-muted-2 mt-2">Your badge pauses if you earn nothing for {rules.pauseAfterDays} days after a LIVE.</p>
      <h3 className="text-sm font-semibold mt-5 mb-1">Top members</h3>
      {club.members.length === 0 && <p className="text-sm text-muted-2">No one has joined yet.</p>}
      {club.members.map((m, i) => (
        <div key={m.user.id} className="flex items-center gap-3 py-2">
          <span className="w-5 text-sm font-semibold">{i + 1}</span>
          <Avatar src={m.user.avatarUrl} alt={m.user.displayName} size="sm" />
          <span className="flex-1 min-w-0 truncate text-sm">@{m.user.username}</span>
          <FanBadge level={m.level} paused={m.paused} />
        </div>
      ))}
    </div>
  );
}
