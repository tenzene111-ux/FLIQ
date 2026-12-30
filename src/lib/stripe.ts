import Stripe from "stripe";
import { CURRENCY } from "@/lib/money-rules";

let cached: Stripe | null = null;

/** Throws a clear error at call time (not import time) if Stripe isn't configured, rather than silently no-op'ing a real-money flow. */
export function getStripe(): Stripe {
  if (cached) return cached;
  const key = process.env.STRIPE_SECRET_KEY;
  if (!key) {
    throw new Error("STRIPE_SECRET_KEY is not configured — coin purchases are unavailable until it's set.");
  }
  cached = new Stripe(key);
  return cached;
}

/**
 * Stripe can't charge or pay out ngultrum, so while FLIQ's money is in Nu.
 * nothing is sold or cashed out through it, even with a key. Checking the
 * currency here means a Nu. amount can never be charged as dollars.
 */
const NOT_ON_STRIPE = new Set(["btn"]);
export function canUseStripe(currency: string = CURRENCY): boolean {
  return isStripeConfigured() && !NOT_ON_STRIPE.has(currency.toLowerCase());
}

export function isStripeConfigured(): boolean {
  return !!process.env.STRIPE_SECRET_KEY;
}
