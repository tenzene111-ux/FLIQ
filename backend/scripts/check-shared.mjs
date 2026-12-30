// Checks that the rule files in src/core/ are exact copies of the website's
// src/lib/ files, apart from their import lines. See src/core/README.md.
//   node scripts/check-shared.mjs          check (CI)
//   node scripts/check-shared.mjs --write  copy the website's files over
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = join(dirname(fileURLToPath(import.meta.url)), "..");
const SHARED = ["serialize", "social", "ranking", "recommend", "moderation", "kv", "rate-limit", "presence", "live-events", "supabase-auth", "live-chat", "agora", "pk", "wallet", "ledger", "live-access", "money-rules", "notify-live", "live-video", "creator-analytics", "messaging", "gift-tiers", "live-gifts", "capsules", "r2", "capsule-routes", "capsule-handlers", "choices", "choice-routes", "choice-handlers", "route-reply", "sound-handlers", "dna", "dna-handlers", "cocreate", "cocreate-handlers", "proof", "proof-handlers", "memory", "memory-handlers", "agent", "agent-handlers", "voice", "voice-handlers", "portals", "portals-handlers", "eventverse", "eventverse-handlers", "opportunity", "opportunity-handlers", "dream", "dream-handlers", "spot", "spot-handlers", "mirror", "mirror-handlers", "realm", "realm-handlers", "publish", "scheduled-posts", "comment-media", "playlist-handlers", "fan-club", "fan-club-handlers", "live-goals", "live-settings", "family"];
const IMPORTS = [
  [`from "@/lib/db";`, `from "../prisma/client.js";`],
  [`from "@/lib/kv";`, `from "./kv.js";`],
  [`from "@/lib/captions";`, `from "./captions.js";`],
  [`from "@/lib/agora";`, `from "./agora.js";`],
  [`from "@/lib/live-chat";`, `from "./live-chat.js";`],
  [`from "@/lib/ledger";`, `from "./ledger.js";`],
  [`from "@/lib/social";`, `from "./social.js";`],
  [`from "@/lib/presence";`, `from "./presence.js";`],
  [`from "@/lib/gift-tiers";`, `from "./gift-tiers.js";`],
  [`from "@/lib/messaging";`, `from "./messaging.js";`],
  [`from "@/lib/serialize";`, `from "./serialize.js";`],
  [`from "@/lib/r2";`, `from "./r2.js";`],
  [`from "@/lib/capsules";`, `from "./capsules.js";`],
  [`from "@/lib/capsule-routes";`, `from "./capsule-routes.js";`],
  [`from "@/lib/choices";`, `from "./choices.js";`],
  [`from "@/lib/choice-routes";`, `from "./choice-routes.js";`],
  [`from "@/lib/route-reply";`, `from "./route-reply.js";`],
  [`from "@/lib/wallet";`, `from "./wallet.js";`],
  [`from "@/lib/money-rules";`, `from "./money-rules.js";`],
  [`from "@/lib/dna";`, `from "./dna.js";`],
  [`from "@/lib/cocreate";`, `from "./cocreate.js";`],
  [`from "@/lib/proof";`, `from "./proof.js";`],
  [`from "@/lib/memory";`, `from "./memory.js";`],
  [`from "@/lib/agent";`, `from "./agent.js";`],
  [`from "@/lib/voice";`, `from "./voice.js";`],
  [`from "@/lib/portals";`, `from "./portals.js";`],
  [`from "@/lib/eventverse";`, `from "./eventverse.js";`],
  [`from "@/lib/opportunity";`, `from "./opportunity.js";`],
  [`from "@/lib/dream";`, `from "./dream.js";`],
  [`from "@/lib/spot";`, `from "./spot.js";`],
  [`from "@/lib/mirror";`, `from "./mirror.js";`],
  [`from "@/lib/realm";`, `from "./realm.js";`],
  [`from "@/lib/moderation";`, `from "./moderation.js";`],
  [`from "@/lib/publish";`, `from "./publish.js";`],
  [`from "@/lib/scheduled-posts";`, `from "./scheduled-posts.js";`],
  [`from "@/lib/fan-club";`, `from "./fan-club.js";`],
  [`from "@/lib/family";`, `from "./family.js";`],
  [`from "@/lib/live-gifts";`, `from "./live-gifts.js";`],
  [`from "@/lib/utils";`, `from "../common/http.js";`],
  [`from "@/lib/live-events";`, `from "./live-events.js";`],
];

const write = process.argv.includes("--write");
let differ = 0;
for (const name of SHARED) {
  const websitePath = join(here, "..", "src", "lib", `${name}.ts`);
  const copyPath = join(here, "src", "core", `${name}.ts`);
  let expected = readFileSync(websitePath, "utf8");
  for (const [from, to] of IMPORTS) expected = expected.split(from).join(to);
  const actual = readFileSync(copyPath, "utf8");
  if (actual === expected) continue;
  if (write) {
    writeFileSync(copyPath, expected);
    console.log(`updated src/core/${name}.ts`);
  } else {
    console.error(`src/core/${name}.ts differs from the website's src/lib/${name}.ts`);
    differ++;
  }
}
if (differ) {
  console.error(`\nRun "node scripts/check-shared.mjs --write" in backend/ to copy the website's rules over.`);
  process.exit(1);
}
if (!write) console.log("Shared rules match the website.");
