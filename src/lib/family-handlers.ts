import { randomInt } from "node:crypto";
import { z } from "zod";
import type { FamilyLink } from "@prisma/client";
import { prisma } from "@/lib/db";
import { activeLink } from "@/lib/family";
import { type Reply, fail, ok } from "@/lib/route-reply";
import { publicUserSelect, serializeUserBrief } from "@/lib/serialize";

// Family Pairing (/api/family/...).
//   GET    /family                       my parent (and their rules), and the teens I look after
//   POST   /family/code                  a parent's code to show their teen
//   GET    /family/code/:code            whose code it is, before agreeing
//   POST   /family/join                  { code } a teen agrees to be paired
//   PATCH  /family/teens/:username       change the rules
//   POST   /family/teens/:username/more  { minutes } let them carry on for a while
//   DELETE /family/teens/:username       the parent ends it, straight away
//   POST   /family/leave                 the teen ends it: the rules stop after 48 hours
//   DELETE /family/leave                 the teen changes their mind
//   POST   /family/usage                 { day, seconds } time spent in the app
//   POST   /family/ask                   ask the parent for more time

const CODE_MS = 10 * 60_000;
const LEAVE_MS = 48 * 3600_000;
const ASK_EVERY_MS = 10 * 60_000;
const MAX_TEENS = 5;
const LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no look-alikes (I/1, O/0)

const minuteOfDay = z.number().int().min(0).max(1439).nullable();
const rulesSchema = z
  .object({
    dailyMinutes: z.number().int().min(0).max(1439),
    awayFrom: minuteOfDay,
    awayTo: minuteOfDay,
    searchOff: z.boolean(),
    messagesFrom: z.enum(["everyone", "followers", "none"]),
    privateOnly: z.boolean(),
    words: z.array(z.string().trim().min(1).max(60)).max(50),
  })
  .partial()
  .refine((r) => (r.awayFrom === undefined) === (r.awayTo === undefined) && (r.awayFrom === null) === (r.awayTo === null), {
    message: "Pick both a start and an end",
  });
const usageSchema = z.object({ day: z.string().regex(/^\d{4}-\d\d-\d\d$/), seconds: z.number().int().min(1).max(3600) });

const cleanCode = (code: string) => code.toUpperCase().replace(/[^A-Z0-9]/g, "");

const rulesOf = (l: FamilyLink) => ({
  dailyMinutes: l.dailyMinutes,
  awayFrom: l.awayFrom,
  awayTo: l.awayTo,
  openUntil: l.openUntil?.toISOString() ?? null,
  searchOff: l.searchOff,
  messagesFrom: l.messagesFrom,
  privateOnly: l.privateOnly,
  words: l.words,
  endsAt: l.endsAt?.toISOString() ?? null,
});

/** The last 7 days with any use, newest first. */
async function days(userId: string) {
  return prisma.screenDay.findMany({ where: { userId }, orderBy: { day: "desc" }, take: 7, select: { day: true, seconds: true } });
}

async function tell(recipientId: string, actorId: string, commentText: string) {
  await prisma.notification.create({ data: { recipientId, actorId, type: "family", commentText } });
}

async function overview(me: string): Promise<Reply> {
  const [mine, teens] = await Promise.all([
    prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() }, include: { parent: { select: publicUserSelect } } }),
    prisma.familyLink.findMany({
      where: { parentId: me, ...activeLink() },
      include: { teen: { select: { ...publicUserSelect, _count: { select: { followers: true, following: true } } } } },
      orderBy: { createdAt: "asc" },
    }),
  ]);
  return ok({
    parent: mine ? { user: serializeUserBrief(mine.parent), rules: rulesOf(mine), days: await days(me) } : null,
    teens: await Promise.all(
      teens.map(async (l) => ({
        user: serializeUserBrief(l.teen),
        rules: rulesOf(l),
        days: await days(l.teenId),
        followers: l.teen._count.followers,
        following: l.teen._count.following,
        askedAt: l.askedAt?.toISOString() ?? null,
      })),
    ),
  });
}

async function newCode(me: string): Promise<Reply> {
  const [asTeen, teens] = await Promise.all([
    prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() }, select: { teenId: true } }),
    prisma.familyLink.count({ where: { parentId: me, ...activeLink() } }),
  ]);
  if (asTeen) return fail("An account looked after by a parent can't be a parent", 409);
  if (teens >= MAX_TEENS) return fail(`You can pair with up to ${MAX_TEENS} teens`, 409);
  const code = Array.from({ length: 8 }, () => LETTERS[randomInt(LETTERS.length)]).join("");
  const fields = { code, expiresAt: new Date(Date.now() + CODE_MS) };
  await prisma.familyCode.upsert({ where: { parentId: me }, create: { parentId: me, ...fields }, update: fields });
  return ok({ code, expiresAt: fields.expiresAt.toISOString() });
}

const GONE = fail("That code is wrong or has run out. Ask for a new one.", 404);

async function parentOfCode(code: string, me: string) {
  const row = await prisma.familyCode.findUnique({
    where: { code: cleanCode(code) },
    include: { parent: { select: { ...publicUserSelect, status: true } } },
  });
  return row && row.expiresAt > new Date() && row.parentId !== me && row.parent.status === "active" ? row : null;
}

async function join(me: string, code: string): Promise<Reply> {
  const row = await parentOfCode(code, me);
  if (!row) return GONE;
  const [mine, asParent, teens] = await Promise.all([
    prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() } }),
    prisma.familyLink.count({ where: { parentId: me, ...activeLink() } }),
    prisma.familyLink.count({ where: { parentId: row.parentId, ...activeLink() } }),
  ]);
  if (mine) return fail("This account is already paired with a parent", 409);
  if (asParent) return fail("You're the parent of another account, so you can't be paired as a teen", 409);
  if (teens >= MAX_TEENS) return fail(`They already look after ${MAX_TEENS} accounts`, 409);

  const joined = await prisma.$transaction(async (tx) => {
    // Taking the code out first means only one account can use it.
    const used = await tx.familyCode.deleteMany({ where: { parentId: row.parentId, code: row.code } });
    if (!used.count) return false;
    await tx.familyLink.deleteMany({ where: { teenId: me, endsAt: { lte: new Date() } } });
    await tx.familyLink.create({ data: { teenId: me, parentId: row.parentId } });
    return true;
  });
  if (!joined) return GONE;
  await tell(row.parentId, me, "is now paired with you in Family Pairing.");
  return overview(me);
}

async function setRules(link: FamilyLink, body: unknown): Promise<Reply> {
  const parsed = rulesSchema.safeParse(body);
  if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Invalid input", 422);
  const rules = parsed.data;
  if (rules.awayFrom !== undefined && rules.awayFrom !== null && rules.awayFrom === rules.awayTo) {
    return fail("The start and end can't be the same", 422);
  }
  const saved = await prisma.familyLink.update({ where: { teenId: link.teenId }, data: rules });
  if (rules.privateOnly) {
    await prisma.user.update({ where: { id: link.teenId }, data: { isPrivate: true } });
    await prisma.userSettings.upsert({
      where: { userId: link.teenId },
      create: { userId: link.teenId, privateAccount: true },
      update: { privateAccount: true },
    });
  }
  return ok({ rules: rulesOf(saved) });
}

async function ask(me: string): Promise<Reply> {
  const { count } = await prisma.familyLink.updateMany({
    where: { teenId: me, AND: [activeLink(), { OR: [{ askedAt: null }, { askedAt: { lt: new Date(Date.now() - ASK_EVERY_MS) } }] }] },
    data: { askedAt: new Date() },
  });
  const link = await prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() }, select: { parentId: true } });
  if (!link) return fail("This account isn't paired with a parent", 404);
  if (!count) return fail("You already asked. Wait a few minutes before asking again.", 429);
  await tell(link.parentId, me, "is asking for more time on FLIQ.");
  return ok({ asked: true });
}

async function usage(me: string, body: unknown): Promise<Reply> {
  const parsed = usageSchema.safeParse(body);
  if (!parsed.success) return fail("Invalid input", 422);
  // The phone's own date may be a day either side of the server's.
  if (Math.abs(Date.parse(parsed.data.day) - Date.now()) > 2 * 86_400_000) return fail("Invalid day", 422);
  if (!(await prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() }, select: { teenId: true } }))) {
    return fail("This account isn't paired with a parent", 404);
  }
  const { day, seconds } = parsed.data;
  await prisma.screenDay.upsert({
    where: { userId_day: { userId: me, day } },
    create: { userId: me, day, seconds },
    update: { seconds: { increment: seconds } },
  });
  return overview(me);
}

export async function family(method: string, path: string[], me: string, body: unknown): Promise<Reply> {
  const [first, second, third] = path;
  const route = `${method} ${first ?? ""}`;

  if (path.length === 0 && method === "GET") return overview(me);
  if (first === "code" && path.length === 1 && method === "POST") return newCode(me);
  if (route === "GET code" && path.length === 2) {
    const row = await parentOfCode(second, me);
    return row ? ok({ parent: serializeUserBrief(row.parent) }) : GONE;
  }
  if (route === "POST join" && path.length === 1) {
    const parsed = z.object({ code: z.string().min(1).max(40) }).safeParse(body);
    return parsed.success ? join(me, parsed.data.code) : fail("Enter the code", 422);
  }
  if (route === "POST usage" && path.length === 1) return usage(me, body);
  if (route === "POST ask" && path.length === 1) return ask(me);
  if (first === "leave" && path.length === 1 && (method === "POST" || method === "DELETE")) {
    const link = await prisma.familyLink.findFirst({ where: { teenId: me, ...activeLink() } });
    if (!link) return fail("This account isn't paired with a parent", 404);
    const leaving = method === "POST";
    // Asking twice doesn't push the end back.
    if (leaving !== Boolean(link.endsAt)) {
      await prisma.familyLink.update({ where: { teenId: me }, data: { endsAt: leaving ? new Date(Date.now() + LEAVE_MS) : null } });
      await tell(link.parentId, me, leaving ? "left Family Pairing. Your settings stop in 48 hours." : "is staying in Family Pairing.");
    }
    return overview(me);
  }

  if (first === "teens" && second) {
    const link = await prisma.familyLink.findFirst({
      where: { parentId: me, teen: { username: second.toLowerCase() }, ...activeLink() },
    });
    if (!link) return fail("You aren't paired with this account", 404);
    if (path.length === 2 && method === "PATCH") return setRules(link, body);
    if (path.length === 2 && method === "DELETE") {
      await prisma.familyLink.delete({ where: { teenId: link.teenId } });
      await tell(link.teenId, me, "ended Family Pairing with you.");
      return overview(me);
    }
    if (path.length === 3 && third === "more" && method === "POST") {
      const parsed = z.object({ minutes: z.number().int().min(5).max(120) }).safeParse(body);
      if (!parsed.success) return fail("Pick how long", 422);
      const { minutes } = parsed.data;
      const saved = await prisma.familyLink.update({
        where: { teenId: link.teenId },
        data: { openUntil: new Date(Date.now() + minutes * 60_000), askedAt: null },
      });
      await tell(link.teenId, me, `gave you ${minutes} more minutes on FLIQ.`);
      return ok({ rules: rulesOf(saved) });
    }
  }
  return fail("Not found", 404);
}
