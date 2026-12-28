// 2-step verification: after the password, a 6-digit code from an
// authenticator app or an email (or a one-time backup code).
//
// Google and Apple sign-in skip it, because those accounts have their own.
import crypto from "node:crypto";
import jwt from "jsonwebtoken";
import { prisma } from "@/lib/db";
import { verifyPassword } from "@/lib/auth";
import { rateLimit } from "@/lib/rate-limit";
import { hasMailer, isDevMailer, sendEmail } from "@/lib/mailer";
import { dropAuthPassword, softly, syncAuthPassword } from "@/lib/supabase-auth";

const JWT_SECRET = process.env.JWT_SECRET || "dev-secret-change-in-production";
// Never the session secret itself: a ticket must not work as a session.
const TICKET_SECRET = `${JWT_SECRET}:two-step`;
const BOX_KEY = crypto.createHash("sha256").update(`${JWT_SECRET}:two-step-key`).digest();

const MAX_TRIES = 5;
const TRIES_WINDOW_MS = 15 * 60_000;
const EMAIL_CODE_MS = 10 * 60_000;
const STEP_SECONDS = 30;

export type Method = "app" | "email";
export type Problem = { error: string; status: number };

const hash = (code: string) => crypto.createHmac("sha256", BOX_KEY).update(code).digest("hex");
const same = (a: string, b: string) => a.length === b.length && crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));
const digits = (code: string) => code.replace(/[\s-]/g, "");

// ---- Authenticator app codes (TOTP, RFC 6238) ----

const BASE32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

export function base32(bytes: Buffer) {
  let bits = "";
  for (const b of bytes) bits += b.toString(2).padStart(8, "0");
  return (bits.match(/.{1,5}/g) ?? []).map((g) => BASE32[parseInt(g.padEnd(5, "0"), 2)]).join("");
}

function fromBase32(text: string) {
  const bits = [...text].map((c) => BASE32.indexOf(c).toString(2).padStart(5, "0")).join("");
  return Buffer.from((bits.match(/.{8}/g) ?? []).map((g) => parseInt(g, 2)));
}

export function appCode(secret: string, step: number) {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = crypto.createHmac("sha1", fromBase32(secret)).update(counter).digest();
  const at = mac[19] & 0xf;
  return String((mac.readUInt32BE(at) & 0x7fffffff) % 1_000_000).padStart(6, "0");
}

/** The time slot a code belongs to (now, or 30 seconds either side), or null. */
function matchingStep(secret: string, code: string) {
  const now = Math.floor(Date.now() / 1000 / STEP_SECONDS);
  return [now, now - 1, now + 1].find((step) => same(appCode(secret, step), code)) ?? null;
}

// The key is kept encrypted, so a copy of the database alone can't make codes.
function seal(text: string) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", BOX_KEY, iv);
  const body = Buffer.concat([c.update(text, "utf8"), c.final()]);
  return Buffer.concat([iv, c.getAuthTag(), body]).toString("base64");
}

function unseal(box: string) {
  try {
    const raw = Buffer.from(box, "base64");
    const d = crypto.createDecipheriv("aes-256-gcm", BOX_KEY, raw.subarray(0, 12));
    d.setAuthTag(raw.subarray(12, 28));
    return Buffer.concat([d.update(raw.subarray(28)), d.final()]).toString("utf8");
  } catch {
    return null; // the server secret changed; email codes still work
  }
}

// ---- Status ----

/** Email codes need a real mail service on the live site. */
export const emailCodesWork = () => hasMailer() || isDevMailer();

const hideEmail = (email: string) => email.replace(/^(.)[^@]*(?=@)/, "$1***");

function methodsOf(row: { appOn: boolean; emailOn: boolean }): Method[] {
  return [...(row.appOn ? (["app"] as const) : []), ...(row.emailOn ? (["email"] as const) : [])];
}

export async function status(userId: string) {
  const user = await prisma.user.findUniqueOrThrow({
    where: { id: userId },
    select: { email: true, passwordHash: true, twoStep: true },
  });
  const row = user.twoStep;
  return {
    on: Boolean(row?.enabledAt),
    methods: row ? methodsOf(row) : [],
    backupCodesLeft: row?.enabledAt ? row.backupCodes.length : 0,
    hasPassword: Boolean(user.passwordHash),
    emailAvailable: emailCodesWork(),
    email: hideEmail(user.email),
  };
}

// ---- Signing in ----

type TicketUser = { id: string; email: string; passwordHash: string | null };
// Changing the password makes tickets from the old one useless.
const passwordMark = (user: TicketUser) => hash(user.passwordHash ?? "").slice(0, 16);

/** After a correct password: what to ask for next, or null when 2-step is off. */
export async function challenge(user: TicketUser) {
  const row = await prisma.twoStep.findUnique({ where: { userId: user.id } });
  if (!row?.enabledAt) return null;
  return {
    ticket: jwt.sign({ sub: user.id, pw: passwordMark(user) }, TICKET_SECRET, { expiresIn: "10m" }),
    methods: methodsOf(row),
    email: hideEmail(user.email),
  };
}

/** The person a ticket was made for, or null if it has run out. */
export async function userForTicket(ticket: string) {
  try {
    const { sub, pw } = jwt.verify(ticket, TICKET_SECRET) as { sub: string; pw: string };
    const user = await prisma.user.findUnique({ where: { id: sub } });
    return user && passwordMark(user) === pw ? user : null;
  } catch {
    return null;
  }
}

// ---- Codes ----

/** Counts a guess first, so guesses sent at the same time can't slip past the limit. */
async function takeTry(userId: string) {
  const now = new Date();
  await prisma.twoStep.updateMany({
    where: { userId, triesResetAt: { lt: now } },
    data: { tries: 0, triesResetAt: new Date(now.getTime() + TRIES_WINDOW_MS) },
  });
  const { count } = await prisma.twoStep.updateMany({
    where: { userId, tries: { lt: MAX_TRIES } },
    data: { tries: { increment: 1 } },
  });
  return count > 0;
}

/** Checks a code and uses it up. [setup] also accepts a method that isn't on yet. */
export async function spendCode(userId: string, method: Method | "backup", given: string, setup = false): Promise<Problem | null> {
  if (!(await takeTry(userId))) return { error: "Too many wrong codes. Try again in 15 minutes.", status: 429 };
  const row = await prisma.twoStep.findUnique({ where: { userId } });
  const code = digits(given).toLowerCase();
  let ok = false;

  if (method === "app" && row?.appSecret && (row.appOn || setup)) {
    const secret = unseal(row.appSecret);
    const step = secret ? matchingStep(secret, code) : null;
    if (step !== null) {
      ok = (await prisma.twoStep.updateMany({ where: { userId, lastAppStep: { lt: step } }, data: { lastAppStep: step } })).count > 0;
    }
  } else if (method === "email" && row?.emailCodeHash && (row.emailOn || setup)) {
    const wanted = hash(code);
    if (same(wanted, row.emailCodeHash)) {
      ok =
        (
          await prisma.twoStep.updateMany({
            where: { userId, emailCodeHash: wanted, emailCodeUntil: { gt: new Date() } },
            data: { emailCodeHash: null, emailCodeUntil: null },
          })
        ).count > 0;
    }
  } else if (method === "backup" && row) {
    const wanted = hash(code);
    if (row.backupCodes.includes(wanted)) {
      // Taken out in one statement, so the same code can't be used twice at once.
      ok =
        (await prisma.$executeRaw`UPDATE "TwoStep" SET "backupCodes" = array_remove("backupCodes", ${wanted}) WHERE "userId" = ${userId} AND ${wanted} = ANY("backupCodes")`) > 0;
    }
  }

  if (!ok) return { error: "That code is wrong or has run out", status: 400 };
  await prisma.twoStep.update({ where: { userId }, data: { tries: 0 } });
  return null;
}

/** Emails a new 6-digit code (the previous one stops working). */
export async function sendEmailCode(user: { id: string; email: string }): Promise<Problem | { devCode: string | null }> {
  if (!emailCodesWork()) return { error: "Email codes aren't available right now", status: 503 };
  if (!(await rateLimit(`two-step-email:${user.id}`, 5, 15 * 60_000)).ok) {
    return { error: "Too many emails. Try again in a few minutes.", status: 429 };
  }
  const code = String(crypto.randomInt(1_000_000)).padStart(6, "0");
  const fields = { emailCodeHash: hash(code), emailCodeUntil: new Date(Date.now() + EMAIL_CODE_MS) };
  await prisma.twoStep.upsert({ where: { userId: user.id }, create: { userId: user.id, ...fields }, update: fields });
  try {
    await sendEmail({
      to: user.email,
      subject: `${code} is your Fliq code`,
      html: `<div style="font-family:Arial,sans-serif;font-size:15px;color:#111114"><p>Your Fliq verification code is</p><p style="font-size:32px;font-weight:700;letter-spacing:6px">${code}</p><p>It works for 10 minutes. Never share it with anyone, even someone who says they work for Fliq.</p><p style="color:#77777f;font-size:13px">If this wasn't you, someone may know your password. Change it in Settings.</p></div>`,
    });
  } catch (err) {
    console.error("[two-step] email", err);
    return { error: "Couldn't send the email. Try again.", status: 503 };
  }
  // Only where nothing is really emailed (like the reset-password link).
  return { devCode: isDevMailer() ? code : null };
}

// ---- Turning it on and off ----

/** Every change to 2-step asks for the password again. */
export async function confirmPassword(userId: string, password: string): Promise<Problem | null> {
  if (!(await rateLimit(`two-step-password:${userId}`, 10, 15 * 60_000)).ok) {
    return { error: "Too many attempts. Try again in a few minutes.", status: 429 };
  }
  const { passwordHash } = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { passwordHash: true } });
  if (!passwordHash) return { error: "Your account signs in with Google or Apple. Use 'Forgot password' to add a password first.", status: 400 };
  // Not 401: that would sign the phone app out.
  return (await verifyPassword(password, passwordHash)) ? null : { error: "Password is incorrect", status: 400 };
}

/** A new authenticator key, not in use until a code from it is entered. */
export async function startApp(user: { id: string; username: string }): Promise<Problem | { secret: string; link: string }> {
  const row = await prisma.twoStep.findUnique({ where: { userId: user.id }, select: { appOn: true } });
  if (row?.appOn) return { error: "An authenticator app is already set up", status: 409 };
  const secret = base32(crypto.randomBytes(20));
  const fields = { appSecret: seal(secret), lastAppStep: 0 };
  await prisma.twoStep.upsert({ where: { userId: user.id }, create: { userId: user.id, ...fields }, update: fields });
  return { secret, link: `otpauth://totp/FLIQ:${encodeURIComponent(user.username)}?secret=${secret}&issuer=FLIQ` };
}

export async function newBackupCodes(userId: string) {
  const codes = Array.from({ length: 8 }, () => base32(crypto.randomBytes(5)).toLowerCase());
  await prisma.twoStep.update({ where: { userId }, data: { backupCodes: codes.map(hash) } });
  return codes.map((c) => `${c.slice(0, 4)}-${c.slice(4)}`);
}

/** Turns a method on after its first code. The first method also gives backup codes. */
export async function turnOn(userId: string, method: Method, code: string): Promise<Problem | { backupCodes: string[] | null }> {
  const problem = await spendCode(userId, method, code, true);
  if (problem) return problem;
  await prisma.twoStep.update({ where: { userId }, data: method === "app" ? { appOn: true } : { emailOn: true } });
  const first = await prisma.twoStep.updateMany({ where: { userId, enabledAt: null }, data: { enabledAt: new Date() } });
  if (!first.count) return { backupCodes: null };
  const user = await prisma.user.findUnique({ where: { id: userId }, select: { authUserId: true } });
  await softly("two-step on", () => dropAuthPassword(user?.authUserId ?? null));
  return { backupCodes: await newBackupCodes(userId) };
}

/** Turns one method off, or everything when it was the last one. */
export async function turnOff(userId: string, method?: Method) {
  const row = await prisma.twoStep.findUnique({ where: { userId } });
  if (!row) return;
  const left = method ? methodsOf(row).filter((m) => m !== method) : [];
  if (row.enabledAt && left.length) {
    await prisma.twoStep.update({
      where: { userId },
      data: method === "app" ? { appOn: false, appSecret: null } : { emailOn: false },
    });
    return;
  }
  await prisma.twoStep.delete({ where: { userId } });
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { authUserId: true, passwordHash: true } });
  if (user.passwordHash) await softly("two-step off", () => syncAuthPassword(user.authUserId, user.passwordHash!));
}
