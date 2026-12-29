"use client";

import { useEffect, useState } from "react";
import { Minus, Plus } from "lucide-react";
import { Button } from "@/components/ui/Button";
import { Input } from "@/components/ui/Input";
import { toast } from "@/store/toast";
import { cn } from "@/lib/utils";
import { CoinAmount } from "./GiftFx";

const MAX_GIFTS = 3;
const MAX_TARGET = 9999;

export interface GoalGift {
  id: string;
  name: string;
  emoji: string;
  coinCost: number;
}
export interface Goal {
  description: string;
  items: { gift: GoalGift; target: number; count: number }[];
  reached: boolean;
}

/** The host picks up to 3 gifts and how many of each they hope for. */
export function LiveGoalEditor({ liveId, goal, onDone }: { liveId: string; goal: Goal | null; onDone: () => void }) {
  const [gifts, setGifts] = useState<GoalGift[] | null>(null);
  const [description, setDescription] = useState(goal?.description ?? "");
  const [targets, setTargets] = useState<Record<string, number>>(Object.fromEntries((goal?.items ?? []).map((i) => [i.gift.id, i.target])));
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    fetch("/api/gifts")
      .then((r) => r.json())
      .then((d) => setGifts(d.gifts ?? []))
      .catch(() => setGifts([]));
  }, []);

  const picked = Object.keys(targets);
  function setTarget(id: string, target: number) {
    if (!(id in targets) && picked.length >= MAX_GIFTS) return toast("info", `Pick up to ${MAX_GIFTS} gifts`);
    const next = { ...targets };
    if (target < 1) delete next[id];
    else next[id] = Math.min(MAX_TARGET, target);
    setTargets(next);
  }

  async function save(method: "PUT" | "DELETE") {
    setSaving(true);
    const res = await fetch(`/api/live/${liveId}/goal`, {
      method,
      headers: { "Content-Type": "application/json" },
      body: method === "PUT" ? JSON.stringify({ description, gifts: picked.map((giftId) => ({ giftId, target: targets[giftId] })) }) : undefined,
    }).catch(() => null);
    const data = await res?.json().catch(() => null);
    setSaving(false);
    if (!res?.ok) return toast("error", data?.error || "Couldn't save the goal");
    toast("success", method === "PUT" ? "LIVE goal is on" : "LIVE goal removed");
    onDone();
  }

  return (
    <div className="px-4 pt-3 pb-5 text-white">
      <Input value={description} onChange={(e) => setDescription(e.target.value)} maxLength={60} placeholder="What will you do when it's reached?" aria-label="Goal description" />
      <p className="text-xs text-muted-2 mt-3 mb-1">Pick up to {MAX_GIFTS} gifts and how many of each.</p>
      {gifts === null && <p className="text-sm text-muted-2 py-4">Loading...</p>}
      {gifts?.map((g) => {
        const target = targets[g.id] ?? 0;
        return (
          <div key={g.id} className={cn("flex items-center gap-3 py-2", !target && "opacity-70")}>
            <span className="text-2xl">{g.emoji}</span>
            <span className="flex-1 min-w-0">
              <span className="block text-sm font-semibold truncate">{g.name}</span>
              <CoinAmount coins={g.coinCost} className="text-xs" />
            </span>
            <button onClick={() => setTarget(g.id, target - 1)} disabled={!target} aria-label={`Fewer ${g.name}`} className="w-8 h-8 rounded-full bg-white/10 flex items-center justify-center disabled:opacity-30">
              <Minus size={14} />
            </button>
            <input
              inputMode="numeric"
              value={target}
              aria-label={`How many ${g.name}`}
              onChange={(e) => setTarget(g.id, parseInt(e.target.value.replace(/\D/g, "") || "0", 10))}
              className="w-12 text-center text-sm bg-transparent outline-none"
            />
            <button onClick={() => setTarget(g.id, target + 1)} aria-label={`More ${g.name}`} className="w-8 h-8 rounded-full bg-white/10 flex items-center justify-center">
              <Plus size={14} />
            </button>
          </div>
        );
      })}
      <Button fullWidth className="mt-3" loading={saving} disabled={picked.length === 0} onClick={() => save("PUT")}>
        {goal ? "Update goal" : "Start goal"}
      </Button>
      {goal && (
        <Button fullWidth variant="ghost" className="mt-1 text-danger" disabled={saving} onClick={() => save("DELETE")}>
          Remove goal
        </Button>
      )}
    </div>
  );
}
