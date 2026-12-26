// Checks the sound library against a running website or API: Discover lists
// trending sounds first, search, My sounds, Favorites (save / unsave, signed
// out, a sound that doesn't exist, one person's Favorites never show to
// another) and a sound's page saying whether you saved it.
//   WEBSITE=http://localhost:3000 node scripts/test/sounds-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

// The website allows 20 sign-ins a minute, and the earlier checks in CI use
// some of them, so wait and try again when sign-in is busy.
async function signIn(identifier) {
  for (let attempt = 0; attempt < 12; attempt++) {
    const res = await fetch(`${WEBSITE}/api/auth/login`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
      body: JSON.stringify({ identifier, password: "Password123!" }),
    });
    if (res.status === 429) {
      await new Promise((r) => setTimeout(r, 10_000));
      continue;
    }
    const data = await json(res);
    if (!data.token) throw new Error(`Couldn't sign in as ${identifier} (${res.status})`);
    return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
  }
  throw new Error(`Sign-in stayed busy for ${identifier}`);
}
const me = await signIn("demo@fliq.app");
const other = await signIn("noah@fliq.app");
const call = async (who, method, path) => {
  const res = await fetch(`${WEBSITE}/api${path}`, { method, headers: who?.auth ?? {} });
  return { status: res.status, data: await json(res) };
};

// Two sounds: one used by a fresh video (trending), one only by an old video.
const tag = Date.now().toString(36);
const fresh = await db.sound.create({
  data: { title: `Fresh beat ${tag}`, artist: "checker", coverUrl: "", audioUrl: "https://example.com/a.m4a", duration: 30 },
});
const old = await db.sound.create({
  data: { title: `Old song ${tag}`, artist: "checker", coverUrl: "", audioUrl: "https://example.com/b.m4a", duration: 45 },
});
const mine = await db.sound.create({
  data: { title: `My upload ${tag}`, artist: me.user.username, coverUrl: "", audioUrl: "https://example.com/c.m4a", duration: 20, ownerId: me.user.id },
});
const made = [];
for (const [sound, daysAgo] of [[fresh, 0], [fresh, 1], [old, 40], [old, 41], [old, 42]]) {
  made.push(
    await db.video.create({
      data: {
        userId: other.user.id,
        caption: `sound check ${tag}`,
        videoUrl: "https://example.com/v.mp4",
        thumbnailUrl: "",
        duration: 10,
        status: "published",
        soundId: sound.id,
        createdAt: new Date(Date.now() - daysAgo * 86400000),
      },
    }),
  );
}

try {
  // Discover: trending first, with counts.
  const discover = await call(me, "GET", "/sounds");
  const list = discover.data.sounds ?? [];
  const at = (id) => list.findIndex((s) => s.id === id);
  check(discover.status === 200 && at(fresh.id) >= 0 && at(old.id) >= 0, "Discover lists sounds");
  check(at(fresh.id) < at(old.id), "a sound used this week comes before one used more long ago");
  const freshRow = list[at(fresh.id)];
  check(freshRow?.trending === true && freshRow?.videoCount === 2 && freshRow?.isSaved === false, "trending flag, video count and saved flag");
  check(list[at(old.id)]?.trending === false, "an old sound isn't marked trending");

  const search = await call(null, "GET", `/sounds?q=${encodeURIComponent(`Old song ${tag}`)}`);
  check(search.status === 200 && search.data.sounds?.length === 1 && search.data.sounds[0].id === old.id, "search finds by title (signed out too)");
  const searchTrending = await call(null, "GET", `/sounds?q=${encodeURIComponent(`Fresh beat ${tag}`)}`);
  check(searchTrending.data.sounds?.length === 1 && searchTrending.data.sounds[0].id === fresh.id, "search keeps only matching trending sounds");

  const myList = await call(me, "GET", "/sounds?mine=1");
  check(myList.data.sounds?.some((s) => s.id === mine.id) && !myList.data.sounds?.some((s) => s.id === old.id), "My sounds lists only my uploads");
  const signedOutMine = await call(null, "GET", "/sounds?mine=1");
  check(signedOutMine.status === 200 && signedOutMine.data.sounds?.length === 0, "My sounds is empty when signed out");

  // Favorites.
  const outSave = await call(null, "POST", `/sounds/${old.id}/save`);
  check(outSave.status === 401, "saving needs sign-in");
  const missing = await call(me, "POST", "/sounds/nope-not-a-sound/save");
  check(missing.status === 404, "saving a sound that doesn't exist is 404");
  const saved = await call(me, "POST", `/sounds/${old.id}/save`);
  check(saved.status === 200 && saved.data.isSaved === true, "save a sound");
  const again = await call(me, "POST", `/sounds/${old.id}/save`);
  check(again.status === 200, "saving twice is fine");
  const favs = await call(me, "GET", "/sounds?saved=1");
  check(favs.data.sounds?.length >= 1 && favs.data.sounds?.[0]?.id === old.id && favs.data.sounds[0].isSaved === true, "Favorites lists it, newest first");
  const otherFavs = await call(other, "GET", "/sounds?saved=1");
  check(!otherFavs.data.sounds?.some((s) => s.id === old.id), "someone else's Favorites don't include it");
  const outFavs = await call(null, "GET", "/sounds?saved=1");
  check(outFavs.status === 200 && outFavs.data.sounds?.length === 0, "Favorites is empty when signed out");
  const afterSave = await call(me, "GET", `/sounds?q=${encodeURIComponent(`Old song ${tag}`)}`);
  check(afterSave.data.sounds?.[0]?.isSaved === true, "Discover shows it as saved for me");
  const forOther = await call(other, "GET", `/sounds?q=${encodeURIComponent(`Old song ${tag}`)}`);
  check(forOther.data.sounds?.[0]?.isSaved === false, "but not for someone else");

  const page = await call(me, "GET", `/sounds/${old.id}`);
  check(page.status === 200 && page.data.sound?.isSaved === true && page.data.sound?.videoCount === 3 && page.data.videos?.length === 3, "sound page: saved, count and videos");
  const pageOut = await call(null, "GET", `/sounds/${old.id}`);
  check(pageOut.status === 200 && pageOut.data.sound?.isSaved === false, "sound page signed out");
  const noPage = await call(null, "GET", "/sounds/nope-not-a-sound");
  check(noPage.status === 404, "missing sound page is 404");

  const unsaved = await call(me, "DELETE", `/sounds/${old.id}/save`);
  check(unsaved.status === 200 && unsaved.data.isSaved === false, "unsave");
  const favsAfter = await call(me, "GET", "/sounds?saved=1");
  check(!favsAfter.data.sounds?.some((s) => s.id === old.id), "gone from Favorites");
} finally {
  await db.video.deleteMany({ where: { id: { in: made.map((v) => v.id) } } });
  await db.sound.deleteMany({ where: { id: { in: [fresh.id, old.id, mine.id] } } });
  await db.$disconnect();
}

if (failed) {
  console.error(`\n${failed} sound check(s) failed`);
  process.exit(1);
}
console.log("\nAll sound checks passed.");
