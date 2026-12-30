"use client";

import { useCallback, useEffect, useState } from "react";

export type PayoutBreakdownData = { grossCents: number; bankFeeCents: number; taxCents: number; netCents: number };

export interface MonetizationData {
  joined: boolean;
  eligibility: { eligible: boolean; checks: { id: string; label: string; have: number; need: number; met: boolean }[] };
  creatorSharePercent: number;
  earnings: { cashableDiamonds: number; cashableCents: number; last30DaysDiamonds: number; lifetimeDiamonds: number; lifetimeCents: number };
  payouts: {
    available: boolean;
    connected: boolean;
    enabled: boolean;
    minCents: number;
    breakdown: PayoutBreakdownData;
    history: { id: string; amountCents: number; currency: string; bankFeeCents: number; taxCents: number; status: string; createdAt: string }[];
  };
}

export function useMonetization() {
  const [data, setData] = useState<MonetizationData | null>(null);
  const [error, setError] = useState(false);
  const reload = useCallback(() => {
    setError(false);
    fetch("/api/creator/monetization", { cache: "no-store" })
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then(setData)
      .catch(() => setError(true));
  }, []);
  useEffect(reload, [reload]);
  return { data, error, reload };
}
