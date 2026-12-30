import { NextRequest, NextResponse } from "next/server";
import { pushForRow, pushHookSecretMatches } from "@/lib/push";

// The database calls this (through pg_net) right after a notification or a
// message is saved; see the push migration. Only the row id comes in, with the
// shared secret stored in "PushHook"; the details are read here.
export async function POST(req: NextRequest) {
  if (!(await pushHookSecretMatches(req.headers.get("x-fliq-push-secret")))) {
    return NextResponse.json({ error: "Not allowed" }, { status: 401 });
  }
  const body = (await req.json().catch(() => null)) as { kind?: unknown; id?: unknown } | null;
  const kind = body?.kind;
  const id = body?.id;
  if ((kind !== "notification" && kind !== "message") || typeof id !== "string" || id.length > 64) {
    return NextResponse.json({ error: "Bad request" }, { status: 400 });
  }
  try {
    const result = await pushForRow(kind, id);
    return NextResponse.json({ ok: true, ...(result ?? {}) });
  } catch (err) {
    console.error("[push] couldn't send", err);
    return NextResponse.json({ ok: false }, { status: 500 });
  }
}
