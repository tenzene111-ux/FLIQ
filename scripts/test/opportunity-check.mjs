// Checks FLIQ OPPORTUNITY against a running website or API: listings (brand,
// project, service), scam patterns and new-account checks holding listings,
// marketplace profiles, creator matching with PROOF verified skills,
// invitations, applications with warnings, shortlisting, deal chats,
// contracts with milestones paid through coin escrow (fund, deliver, ask for
// changes, approve, refund, automatic payout), FLIQ's commission, disputes
// resolved by the team, reports, blocks and earnings totals.
//   WEBSITE=http://localhost:3000 node scripts/test/opportunity-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

// Sign-in allows 20 tries a minute from one address, so wait when it's busy.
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
const raw = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
};
const call = (who, method, path, body) => raw(who, method, `/opportunity${path}`, body);

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const jess = await signIn("jessica@fliq.app");
const liam = await signIn("liam@fliq.app");
const team = await signIn("team@fliq.app");
const people = [demo, noah, ava, jess, liam, team];
const ids = people.map((p) => p.user.id);
const [D, N, A, J, L] = ids;
const started = new Date();

async function cleanUp() {
  await db.contract.deleteMany({ where: { OR: [{ clientId: { in: ids } }, { creatorId: { in: ids } }] } });
  const mine = await db.opportunity.findMany({ where: { ownerId: { in: ids } }, select: { id: true } });
  await db.marketFlag.deleteMany({ where: { OR: [{ reporterId: { in: ids } }, { targetId: { in: [...ids, ...mine.map((o) => o.id)] } }] } });
  await db.opportunity.deleteMany({ where: { ownerId: { in: ids } } });
  await db.marketProfile.deleteMany({ where: { userId: { in: ids } } });
  await db.credential.deleteMany({ where: { holderId: { in: ids }, sourceKey: "opportunity-check" } });
}

const savedUsers = await db.user.findMany({ where: { id: { in: ids } }, select: { id: true, createdAt: true } });
const savedWallets = await db.userWallet.findMany({ where: { userId: { in: ids } } });
await cleanUp();
// Accounts made a month ago, so paid listings aren't held for being new.
await db.user.updateMany({ where: { id: { in: ids } }, data: { createdAt: new Date(Date.now() - 30 * 86_400_000) } });
for (const id of ids) {
  await db.userWallet.upsert({ where: { userId: id }, create: { userId: id, balance: 1000, diamonds: 0 }, update: { balance: 1000, diamonds: 0 } });
}
const wallet = (id) => db.userWallet.findUnique({ where: { userId: id } });

try {
  // ---------- signed out ----------
  const out = await call(null, "GET", "?tab=brand");
  check(out.status === 200 && Array.isArray(out.data.listings), "anyone can browse listings");
  check((await call(null, "POST", "", {})).status === 401, "posting needs an account");
  check((await call(null, "GET", "/deals")).status === 401, "deals need an account");
  if (WEBSITE.includes(":4000")) check(out.servedBy === "fliq-api", "the AWS API answers OPPORTUNITY itself");

  // ---------- listings ----------
  const brand = {
    kind: "brand",
    title: "Edit 3 launch videos for our sneaker drop",
    description: "We need three short vertical edits with captions and music for our new sneaker launch next month.",
    category: "Video editing",
    skills: ["Video editing", "Captions"],
    budgetCoins: 500,
  };
  const made = await call(demo, "POST", "", brand);
  check(made.status === 201 && made.data.listing?.status === "open" && /^O/.test(made.data.listing.code), "a brand posts a paid listing, open at once");
  const code = made.data.listing.code;
  check((await call(demo, "POST", "", { ...brand, description: "too short" })).status === 400, "a too-short description is refused");
  check((await call(demo, "POST", "", { ...brand, kind: "lottery" })).status === 400, "unknown listing kinds are refused");

  const scam = await call(demo, "POST", "", { ...brand, title: "Easy money for creators", description: "Pay a small registration fee first, then message me on whatsapp to get started today." });
  check(scam.status === 201 && scam.data.listing.status === "held" && /FLIQ/.test(scam.data.listing.holdReason ?? ""), "a listing with scam patterns waits for the FLIQ team");
  const scamCode = scam.data.listing.code;
  check((await call(jess, "GET", `/${scamCode}`)).status === 404, "held listings are hidden from others");
  const pub = await call(jess, "GET", "?tab=brand");
  check(pub.data.listings.some((l) => l.code === code) && !pub.data.listings.some((l) => l.code === scamCode), "the public list shows open listings only");
  const mine = await call(demo, "GET", "?tab=mine");
  check(mine.data.listings.some((l) => l.code === scamCode && l.holdReason), "the owner sees their held listing and why");

  await db.user.update({ where: { id: L }, data: { createdAt: new Date() } });
  const young = await call(liam, "POST", "", { ...brand, title: "Paid dance video", description: "Looking for a dancer to film a short routine for our brand page next week." });
  check(young.status === 201 && young.data.listing.status === "held", "paid listings from brand-new accounts are checked first");
  await db.user.update({ where: { id: L }, data: { createdAt: new Date(Date.now() - 30 * 86_400_000) } });

  const viewed = await call(jess, "GET", `/${code}`);
  check(viewed.status === 200 && viewed.data.listing.title === brand.title && viewed.data.listing.views === undefined, "others see the listing but not its private numbers");
  check(typeof viewed.data.commissionPct === "number", "the listing says FLIQ's commission");
  const signedOutView = await call(null, "GET", `/${code}`);
  check(signedOutView.status === 200, "an open listing can be shown signed out (link previews)");

  // ---------- profiles and matching ----------
  const prof = await call(noah, "PATCH", "/profile", { openToWork: true, headline: "Video editing for brands", skills: ["Video editing", "Dance"], rateNote: "From 200 coins a video" });
  check(prof.status === 200 && prof.data.profile.openToWork === true && prof.data.profile.skills.length === 2, "a creator opens their marketplace profile");
  check((await call(noah, "PATCH", "/profile", { headline: "email me at noah@example.com" })).status === 400, "contact details in a profile are refused");
  await db.credential.create({
    data: { holderId: N, kind: "skill", title: "Video editing", issuer: "peer", status: "active", code: `OPPCHK${Date.now()}`, sourceKey: "opportunity-check" },
  });
  const p2 = await call(noah, "GET", "/profile");
  check(p2.data.verifiedSkills.includes("Video editing"), "PROOF verified skills show on the marketplace profile");

  const matches = await call(demo, "GET", `/${code}/matches`);
  const nm = matches.data.matches?.find((m) => m.user.username === noah.user.username);
  check(matches.status === 200 && nm && nm.why.some((w) => /Verified skill/.test(w)), "matching finds the creator and says why (verified skill)");
  check((await call(jess, "GET", `/${code}/matches`)).status === 404, "only the owner sees matches");
  const forYou = await call(noah, "GET", "?tab=for-you");
  const fy = forYou.data.listings.find((l) => l.code === code);
  check(forYou.data.personalised === true && fy && fy.why.length > 0, "the creator's For you tab ranks the listing with reasons");
  check((await call(demo, "POST", `/${code}/invite`, { username: noah.user.username })).status === 200, "the brand invites a matched creator to apply");
  check((await call(demo, "POST", `/${code}/invite`, { username: ava.user.username })).status === 403, "creators who aren't open to work can't be invited");
  const invited = await db.notification.findFirst({ where: { recipientId: N, type: "opportunity", commentText: { contains: `[o:${code}]` } } });
  check(Boolean(invited), "the invite reaches the creator");

  // ---------- applications ----------
  const ap = await call(noah, "POST", `/${code}/apply`, { message: "I edit sneaker content every week, happy to do all three.", proposedCoins: 500, plan: [{ title: "First edit", coins: 300 }, { title: "Two more", coins: 200 }] });
  check(ap.status === 201, "a creator applies with a proposal");
  check((await call(noah, "POST", `/${code}/apply`, { message: "Applying a second time please" })).status === 409, "applying twice is refused");
  check((await call(demo, "POST", `/${code}/apply`, { message: "Applying to my own listing" })).status === 400, "owners can't apply to their own listing");
  const aw = await call(ava, "POST", `/${code}/apply`, { message: "Message me on telegram and pay via paypal, faster." });
  check(aw.status === 201, "another creator applies");
  const apps = await call(demo, "GET", `/${code}/applications`);
  const noahApp = apps.data.applications?.find((a) => a.applicant.username === noah.user.username);
  const avaApp = apps.data.applications?.find((a) => a.applicant.username === ava.user.username);
  check(apps.data.applications?.length === 2, "the owner sees both applications");
  check(avaApp?.warning && !noahApp?.warning, "an application with off-platform payment talk carries a warning");
  check(noahApp?.verifiedSkills.includes("Video editing"), "applications show the applicant's verified skills");
  check((await call(jess, "GET", `/${code}/applications`)).status === 404, "others can't read applications");
  check((await call(demo, "PATCH", `/applications/${noahApp.id}`, { status: "shortlisted" })).data.application?.status === "shortlisted", "the owner shortlists");
  check((await call(demo, "PATCH", `/applications/${avaApp.id}`, { status: "declined" })).data.application?.status === "declined", "the owner declines");
  const chat = await call(noah, "POST", `/applications/${noahApp.id}/chat`);
  check(chat.status === 200 && chat.data.conversationId, "applicant and brand get a chat");
  const parts = await db.conversationParticipant.findMany({ where: { conversationId: chat.data.conversationId } });
  check(parts.length === 2 && parts.every((p) => !p.isRequest), "the deal chat isn't a message request");
  check((await call(jess, "POST", `/applications/${noahApp.id}/chat`)).status === 404, "outsiders can't open the deal chat");

  // ---------- contract and escrow ----------
  const offer = await call(demo, "POST", "/contracts", {
    applicationId: noahApp.id,
    title: "Sneaker launch edits",
    terms: "Three vertical edits, 30-60 seconds, captions included, two rounds of changes.",
    milestones: [
      { title: "First edit", coins: 300 },
      { title: "Two more edits", coins: 200 },
    ],
  });
  check(offer.status === 201 && offer.data.contract.status === "offered" && offer.data.contract.me === "client", "the brand sends a contract with milestones");
  const k = offer.data.contract.code;
  check(offer.data.contract.creatorGets === 450, "the contract shows what the creator gets after 10% commission");
  check((await call(avaApp && ava, "POST", "/contracts", { applicationId: avaApp.id, title: "x deal", terms: "some terms here", milestones: [{ title: "a", coins: 1 }] })).status === 409, "declined applications can't get contracts");
  check((await call(demo, "POST", `/contracts/${k}/accept`)).status === 409, "the sender can't accept their own offer");
  check((await call(jess, "GET", `/contracts/${k}`)).status === 404, "outsiders can't see the contract");
  const accepted = await call(noah, "POST", `/contracts/${k}/accept`);
  check(accepted.data.contract?.status === "active", "the creator accepts");
  check((await db.opportunityApplication.findUnique({ where: { id: noahApp.id } }))?.status === "hired", "the application is marked hired");

  const [m1, m2] = accepted.data.contract.milestones;
  check((await call(noah, "POST", `/contracts/${k}/milestones/${m1.id}/fund`)).status === 409, "only the client can fund");
  check((await call(noah, "POST", `/contracts/${k}/milestones/${m1.id}/submit`, { note: "done" })).status === 409, "work can't be delivered before the milestone is funded");
  const funded = await call(demo, "POST", `/contracts/${k}/milestones/${m1.id}/fund`);
  check(funded.data.contract?.milestones[0].status === "funded", "the brand funds the first milestone");
  check((await wallet(D)).balance === 700, "300 coins leave the brand's wallet into escrow");
  const esc = await db.ledgerEntry.findFirst({ where: { userId: D, kind: "deal_escrow", refId: m1.id } });
  check(esc?.amount === -300, "the escrow is in the ledger");

  await db.userWallet.update({ where: { userId: D }, data: { balance: 10 } });
  check((await call(demo, "POST", `/contracts/${k}/milestones/${m2.id}/fund`)).status === 402, "funding without enough coins is refused");
  await db.userWallet.update({ where: { userId: D }, data: { balance: 700 } });

  const sub = await call(noah, "POST", `/contracts/${k}/milestones/${m1.id}/submit`, { note: "First edit is ready", link: "https://fliqapp.app/v/example" });
  const subM = sub.data.contract?.milestones[0];
  check(subM?.status === "submitted" && subM.autoReleaseAt, "the creator delivers; automatic payout is scheduled");
  const ch = await call(demo, "POST", `/contracts/${k}/milestones/${m1.id}/changes`, { note: "Please shorten the intro" });
  check(ch.data.contract?.milestones[0].status === "funded" && ch.data.contract.milestones[0].changesNote, "the brand asks for changes");
  await call(noah, "POST", `/contracts/${k}/milestones/${m1.id}/submit`, { note: "Shorter intro now" });
  const appr = await call(demo, "POST", `/contracts/${k}/milestones/${m1.id}/approve`);
  check(appr.data.contract?.milestones[0].status === "released", "the brand approves the work");
  check((await wallet(N)).diamonds === 270, "the creator gets 270 diamonds (300 minus 10% commission)");
  check(appr.data.contract.milestones[0].commissionCoins === 30, "FLIQ's 30-coin commission is recorded");
  check((await call(demo, "POST", `/contracts/${k}/milestones/${m1.id}/approve`)).status === 409, "a milestone can't be paid twice");

  await call(demo, "POST", `/contracts/${k}/milestones/${m2.id}/fund`);
  check((await call(demo, "POST", `/contracts/${k}/cancel`)).status === 409, "a contract with coins in escrow can't just be cancelled");
  const dis = await call(noah, "POST", `/contracts/${k}/milestones/${m2.id}/dispute`, { reason: "unresponsive", details: "The brand stopped answering after I sent drafts." });
  check(dis.data.contract?.status === "disputed" && dis.data.contract.milestones[1].status === "disputed", "the creator opens a dispute; the coins stay held");
  check((await call(demo, "POST", `/contracts/${k}/milestones/${m2.id}/dispute`, { reason: "other", details: "Opening a second dispute here." })).status === 409, "one open dispute per milestone");

  const adm = await call(team, "GET", "/admin");
  const theDispute = adm.data.disputes?.find((d) => d.contractCode === k);
  check(adm.status === 200 && theDispute && adm.data.held.some((l) => l.code === scamCode), "the FLIQ team sees disputes and held listings");
  check((await call(jess, "GET", "/admin")).status === 403, "only the FLIQ team can see the review queue");
  const res = await call(team, "POST", `/admin/disputes/${theDispute.id}`, { resolution: "split", creatorPct: 60, note: "Drafts were delivered, final edits weren't." });
  check(res.status === 200, "the team resolves the dispute with a split");
  check((await wallet(N)).diamonds === 270 + 108, "the creator gets 60% (120 coins) minus commission: 108 diamonds");
  check((await wallet(D)).balance === 500 + 80, "the brand gets 40% (80 coins) back");
  const done = await call(demo, "GET", `/contracts/${k}`);
  check(done.data.contract?.status === "completed", "the contract completes when every milestone is settled");
  check(done.data.contract.history.some((h) => h.kind === "dispute_resolved") && done.data.contract.history.length >= 8, "the contract keeps a full history");

  const ndeals = await call(noah, "GET", "/deals");
  check(ndeals.data.summary?.earnedDiamonds === 378 && ndeals.data.summary.commissionPaid === 42, "the creator's earnings and commission are tracked");
  const ddeals = await call(demo, "GET", "/deals");
  check(ddeals.data.summary?.spentCoins === 420 && ddeals.data.summary.refundedToMe === 80, "the brand's spending and refunds are tracked");

  // ---------- a service, refunds and automatic payout ----------
  const svc = await call(noah, "POST", "", { kind: "service", title: "I edit your vertical videos", description: "Send me your clips and I'll cut them into a polished vertical video with captions.", category: "Video editing", skills: ["Video editing"], budgetCoins: 100 });
  check(svc.status === 201 && svc.data.listing.status === "open", "a creator offers a service");
  const book = await call(jess, "POST", `/${svc.data.listing.code}/apply`, { message: "I'd like two videos edited for my channel please." });
  check(book.status === 201, "someone books the service");
  const sApp = (await call(noah, "GET", `/${svc.data.listing.code}/applications`)).data.applications[0];
  const sOffer = await call(noah, "POST", "/contracts", { applicationId: sApp.id, title: "Two channel edits", terms: "Two edits delivered within a week.", milestones: [{ title: "Edit one", coins: 100 }, { title: "Edit two", coins: 50 }] });
  check(sOffer.data.contract?.me === "creator" && sOffer.data.contract.client.username === jess.user.username, "for a service, the person booking pays");
  const sk = sOffer.data.contract.code;
  await call(jess, "POST", `/contracts/${sk}/accept`);
  const [s1, s2] = sOffer.data.contract.milestones;
  await call(jess, "POST", `/contracts/${sk}/milestones/${s1.id}/fund`);
  await call(jess, "POST", `/contracts/${sk}/milestones/${s2.id}/fund`);
  check((await wallet(J)).balance === 850, "the client funds both milestones");
  const refund = await call(noah, "POST", `/contracts/${sk}/milestones/${s2.id}/refund`);
  check(refund.data.contract?.milestones[1].status === "refunded" && (await wallet(J)).balance === 900, "the creator can refund a milestone");
  await call(noah, "POST", `/contracts/${sk}/milestones/${s1.id}/submit`, { note: "Edit one ready" });
  await db.contractMilestone.update({ where: { id: s1.id }, data: { autoReleaseAt: new Date(Date.now() - 1000) } });
  const timers = await import(new URL("../../backend/dist/core/opportunity.js", import.meta.url).href);
  await timers.runOpportunityTimers();
  const auto = await db.contractMilestone.findUnique({ where: { id: s1.id } });
  check(auto?.status === "released" && auto.paidDiamonds === 90, "unanswered deliveries are paid automatically after 7 days");
  check((await db.contract.findUnique({ where: { code: sk } }))?.status === "completed", "the service contract completes");

  // ---------- editing, reports, blocks, team review ----------
  check((await call(jess, "PATCH", `/${code}`, { status: "paused" })).status === 404, "only the owner edits a listing");
  check((await call(demo, "PATCH", `/${code}`, { status: "paused" })).data.listing?.status === "paused", "the owner pauses a listing");
  check((await call(jess, "GET", `/${code}`)).status === 404, "a paused listing is hidden from people who didn't apply");
  check((await call(noah, "GET", `/${code}`)).status === 200, "applicants still see a paused listing");
  const edited = await call(demo, "PATCH", `/${code}`, { description: "Updated brief. Contact our manager on telegram for the details of this launch." });
  check(edited.data.listing?.status === "held", "editing scam patterns into a listing holds it");

  const lst = await call(liam, "POST", "", { kind: "project", title: "Music video crew", description: "Looking for a camera person and an editor for a short music video shoot.", category: "Music", skills: ["Camera"] });
  const lcode = lst.data.listing.code;
  for (const who of [demo, noah, ava]) await call(who, "POST", "/report", { targetType: "opportunity", target: lcode, reason: "fake" });
  await call(demo, "POST", "/report", { targetType: "opportunity", target: lcode, reason: "fake" });
  check((await db.opportunity.findUnique({ where: { code: lcode } }))?.status === "held", "three different reports hold a listing for review");
  check((await db.marketFlag.count({ where: { targetType: "opportunity", reporterId: D, source: "user" } })) >= 1, "reports are saved for the team");
  check((await call(team, "POST", `/admin/listings/${lcode}`, { action: "approve" })).data.status === "open", "the team can put a listing back");
  check((await call(team, "POST", `/admin/listings/${scamCode}`, { action: "remove" })).data.status === "removed", "the team removes a scam listing");

  await db.blockedUser.create({ data: { blockerId: J, blockedId: L } });
  check((await call(jess, "GET", `/${lcode}`)).status === 404, "blocked people don't see each other's listings");
  check(!(await call(jess, "GET", "?tab=project")).data.listings.some((l) => l.code === lcode), "or find them in the list");
  await db.blockedUser.deleteMany({ where: { blockerId: J, blockedId: L } });
  const onProfile = await call(jess, "GET", `/on/user/${liam.user.username}`);
  check(onProfile.data.listings?.some((l) => l.code === lcode), "open listings show on the owner's profile");
  check((await db.notification.count({ where: { type: "opportunity", createdAt: { gte: started } } })) >= 8, "people are notified along the way");
} finally {
  await cleanUp();
  await db.notification.deleteMany({ where: { type: "opportunity", createdAt: { gte: started } } });
  await db.ledgerEntry.deleteMany({ where: { userId: { in: ids }, kind: { startsWith: "deal_" }, createdAt: { gte: started } } });
  await db.blockedUser.deleteMany({ where: { blockerId: J, blockedId: L } });
  for (const u of savedUsers) await db.user.update({ where: { id: u.id }, data: { createdAt: u.createdAt } });
  for (const w of savedWallets) await db.userWallet.update({ where: { userId: w.userId }, data: { balance: w.balance, diamonds: w.diamonds } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ OPPORTUNITY checks passed");
process.exit(failed ? 1 : 0);
