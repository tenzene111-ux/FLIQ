"use client";

import { Avatar } from "@/components/ui/Avatar";
import { Sheet } from "@/components/ui/Sheet";
import { CoinAmount } from "./GiftFx";

interface Person {
  id: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
}

/** GET /api/live/:id/gifts, which only the host may read. */
export interface LiveGiftSummary {
  coins: number;
  diamonds: number;
  giftCount: number;
  topGifters: { user: Person; coins: number }[];
  gifts: { id: string; user: Person; gift: { name: string; emoji: string }; quantity: number; coins: number }[];
}

/** Host: totals, top gifters and every recent gift with its sender and coins. */
export function HostGiftsSheet({ open, onClose, summary }: { open: boolean; onClose: () => void; summary: LiveGiftSummary | null }) {
  return (
    <Sheet open={open} onClose={onClose} title="Gifts in this LIVE" heightClass="h-[60vh]">
      {summary && (
        <div className="px-4 py-3 text-white">
          <CoinAmount coins={summary.coins} className="text-2xl" />
          <p className="text-muted-2 text-xs mt-1">
            You earned {summary.diamonds.toLocaleString("en-US")} diamonds from {summary.giftCount.toLocaleString("en-US")} {summary.giftCount === 1 ? "gift" : "gifts"}
          </p>
          {summary.gifts.length === 0 ? (
            <p className="text-sm text-center py-8">No gifts yet. They show up here as they arrive.</p>
          ) : (
            <>
              <h3 className="text-sm font-semibold mt-5 mb-1">Top gifters</h3>
              {summary.topGifters.map((g, i) => (
                <div key={g.user.id} className="flex items-center gap-3 py-2">
                  <span className="w-5 text-sm font-semibold">{i + 1}</span>
                  <Avatar src={g.user.avatarUrl} alt={g.user.displayName} size="sm" />
                  <span className="flex-1 min-w-0 truncate text-sm">@{g.user.username}</span>
                  <CoinAmount coins={g.coins} className="text-sm" />
                </div>
              ))}
              <h3 className="text-sm font-semibold mt-5 mb-1">Latest gifts</h3>
              {summary.gifts.map((g) => (
                <div key={g.id} className="flex items-center gap-3 py-2">
                  <Avatar src={g.user.avatarUrl} alt={g.user.displayName} size="sm" />
                  <span className="flex-1 min-w-0">
                    <span className="block truncate text-sm">@{g.user.username}</span>
                    <span className="block truncate text-xs text-muted-2">
                      sent {g.gift.emoji} {g.gift.name}
                      {g.quantity > 1 ? ` x${g.quantity}` : ""}
                    </span>
                  </span>
                  <CoinAmount coins={g.coins} className="text-sm" />
                </div>
              ))}
            </>
          )}
        </div>
      )}
    </Sheet>
  );
}
