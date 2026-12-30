import { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { serializeGift } from "./gift-tiers.js";
import { HEART_ME } from "./fan-club.js";
import { move } from "./ledger.js";
import { CURRENCY } from "./money-rules.js";

// Coins come from the one-time starter grant or a real purchase (Stripe on
// the web; app stores on phones) and are spent on gifts. Gifts turn into
// diamonds for the host, which creators in the program cash out — see
// creator-money.ts. All changes go through the ledger (ledger.ts).
export const STARTER_BALANCE = 500;

export async function getOrCreateWallet(userId: string) {
  const existing = await prisma.userWallet.findUnique({ where: { userId } });
  if (existing) return existing;
  try {
    return await prisma.$transaction(async (tx) => {
      await tx.userWallet.create({ data: { userId, balance: 0 } });
      if (STARTER_BALANCE > 0) await move(tx, { userId, currency: "coins", amount: STARTER_BALANCE, kind: "starter", refId: userId });
      return tx.userWallet.findUniqueOrThrow({ where: { userId } });
    });
  } catch (err) {
    // Another request created it at the same moment.
    if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === "P2002") {
      return prisma.userWallet.findUniqueOrThrow({ where: { userId } });
    }
    throw err;
  }
}

const DEFAULT_GIFTS: { name: string; emoji: string; coinCost: number }[] = [
  { name: "Rose", emoji: "🌹", coinCost: 10 },
  { name: "Heart", emoji: "❤️", coinCost: 20 },
  { name: "Fire", emoji: "🔥", coinCost: 50 },
  { name: "Star", emoji: "🌟", coinCost: 100 },
  { name: "Crown", emoji: "👑", coinCost: 500 },
  { name: "Rocket", emoji: "🚀", coinCost: 1000 },
  { name: "Fireworks", emoji: "🎆", coinCost: 4999 },
  { name: "Thunder Dragon", emoji: "🐉", coinCost: 10000 },
];

/** Gifts people can send now, cheapest first, as the apps get them. */
export async function getGiftCatalog() {
  let gifts = await prisma.gift.findMany({ where: { active: true }, orderBy: { coinCost: "asc" } });
  if (gifts.length === 0 && (await prisma.gift.count()) === 0) {
    await prisma.gift.createMany({ data: DEFAULT_GIFTS, skipDuplicates: true });
    gifts = await prisma.gift.findMany({ where: { active: true }, orderBy: { coinCost: "asc" } });
  }
  if (!gifts.some((g) => g.id === HEART_ME.id)) {
    // The gift that joins a Fan Club. Switched off in Admin, it stays off.
    const { count } = await prisma.gift.createMany({ data: [HEART_ME], skipDuplicates: true });
    if (count) gifts = await prisma.gift.findMany({ where: { active: true }, orderBy: { coinCost: "asc" } });
  }
  return gifts.map(serializeGift);
}

// In chhertum (Nu. x 100). Bigger packs give up to 10% more coins; see
// money-rules.ts before making them any cheaper.
const DEFAULT_COIN_PACKAGES: { name: string; coinAmount: number; priceCents: number; sortOrder: number }[] = [
  { name: "Starter", coinAmount: 100, priceCents: 10_000, sortOrder: 0 },
  { name: "Popular", coinAmount: 515, priceCents: 50_000, sortOrder: 1 },
  { name: "Value", coinAmount: 1050, priceCents: 100_000, sortOrder: 2 },
  { name: "Plus", coinAmount: 2700, priceCents: 250_000, sortOrder: 3 },
  { name: "Mega", coinAmount: 5500, priceCents: 500_000, sortOrder: 4 },
];

export async function getCoinPackages() {
  const existing = await prisma.coinPackage.findMany({ where: { active: true }, orderBy: { sortOrder: "asc" } });
  if (existing.length > 0) return existing;
  await prisma.coinPackage.createMany({ data: DEFAULT_COIN_PACKAGES.map((p) => ({ ...p, currency: CURRENCY })) });
  return prisma.coinPackage.findMany({ where: { active: true }, orderBy: { sortOrder: "asc" } });
}
