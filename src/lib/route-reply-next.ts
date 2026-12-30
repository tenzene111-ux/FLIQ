import { NextResponse } from "next/server";
import type { Reply } from "@/lib/route-reply";

/** Sends a shared handler's reply from a Next.js route. */
export const send = (r: Reply) => NextResponse.json(r.body, { status: r.status });
