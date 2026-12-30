"use client";

import { create } from "zustand";

const KEY = "fliq_auto_scroll";

/** Auto scroll: when a video ends, the next one plays by itself. Remembered in this browser. */
export const useAutoScroll = create<{ on: boolean; load: () => void; toggle: () => boolean }>((set, get) => ({
  on: false,
  // Read after the page loads, so the server's page and the browser's match.
  load: () => set({ on: localStorage.getItem(KEY) === "1" }),
  toggle: () => {
    const on = !get().on;
    localStorage.setItem(KEY, on ? "1" : "0");
    set({ on });
    return on;
  },
}));
