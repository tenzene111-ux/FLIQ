// Gift tiers decide how big a gift's animation is, like the big live apps:
// small gifts slide in at the side and stack into combos, large and
// legendary ones take over the whole screen for everyone in the room.
// Shared with the API (backend/src/core/gift-tiers.ts).

export type GiftTier = 1 | 2 | 3 | 4;

export const GIFT_TIERS: { tier: GiftTier; name: string; minCoins: number; durationMs: number; fullScreen: boolean }[] = [
  { tier: 1, name: "Small", minCoins: 0, durationMs: 1500, fullScreen: false },
  { tier: 2, name: "Medium", minCoins: 100, durationMs: 2200, fullScreen: false },
  { tier: 3, name: "Large", minCoins: 1000, durationMs: 3500, fullScreen: true },
  { tier: 4, name: "Legendary", minCoins: 10000, durationMs: 5500, fullScreen: true },
];

/**
 * The tier set in Admin, or the one its price falls in. A gift with a video is
 * at least Large, because only full-screen gifts can play one.
 */
export function giftTier(gift: { coinCost: number; tier?: number | null; animationUrl?: string | null }): GiftTier {
  let tier: GiftTier = 1;
  if (gift.tier && gift.tier >= 1 && gift.tier <= 4) tier = gift.tier as GiftTier;
  else for (const t of GIFT_TIERS) if (gift.coinCost >= t.minCoins) tier = t.tier;
  const video = /\.mp4($|[?#])/i.test(gift.animationUrl ?? "");
  return video && tier < 3 ? 3 : tier;
}

type GiftRow = { id: string; name: string; emoji: string; coinCost: number; tier?: number | null; animationUrl?: string | null; soundUrl?: string | null; iconUrl?: string | null };

/** A gift as the apps get it from the catalog. */
export function serializeGift(gift: GiftRow) {
  return {
    id: gift.id,
    name: gift.name,
    emoji: gift.emoji,
    coinCost: gift.coinCost,
    tier: giftTier(gift),
    animationUrl: gift.animationUrl ?? null,
    soundUrl: gift.soundUrl ?? null,
    iconUrl: gift.iconUrl ?? null,
  };
}

/** What a gift event in LIVE chat carries, so every viewer can play it without another lookup. */
export function giftEventFields(gift: GiftRow) {
  return {
    giftId: gift.id,
    giftName: gift.name,
    giftEmoji: gift.emoji,
    giftTier: giftTier(gift),
    giftAnimationUrl: gift.animationUrl ?? undefined,
    giftSoundUrl: gift.soundUrl ?? undefined,
    giftIconUrl: gift.iconUrl ?? undefined,
  };
}
