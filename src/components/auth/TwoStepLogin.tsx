"use client";

import { useState } from "react";
import { FliqLogo } from "@/components/ui/FliqLogo";
import { Button } from "@/components/ui/Button";
import { Input, Label } from "@/components/ui/Input";
import type { SessionUser } from "@/store/auth";

type Method = "app" | "email" | "backup";
export type TwoStepAsk = { ticket: string; methods: ("app" | "email")[]; email: string };

const LINKS: Record<Method, string> = {
  app: "Use my authenticator app",
  email: "Email me a code",
  backup: "Use a backup code",
};

/** After the password: the 2-step verification code. */
export function TwoStepLogin({ ask, onDone, onBack }: { ask: TwoStepAsk; onDone: (user: SessionUser) => void; onBack: () => void }) {
  const [method, setMethod] = useState<Method>(ask.methods[0] ?? "backup");
  const [code, setCode] = useState("");
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  async function send(body: { method: Method; code?: string }) {
    setError(null);
    setLoading(true);
    try {
      const res = await fetch("/api/auth/two-step/login", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ticket: ask.ticket, ...body }),
      });
      const data = await res.json();
      if (!res.ok) setError(data.error || "Something went wrong");
      else if (data.user) onDone(data.user);
      else setSent(true);
    } catch {
      setError("Check your connection and try again.");
    } finally {
      setLoading(false);
    }
  }

  function choose(next: Method) {
    setMethod(next);
    setCode("");
    setError(null);
    if (next === "email") send({ method: "email" });
  }

  const waitingToSend = method === "email" && !sent;
  const hint = {
    app: "Enter the 6-digit code from your authenticator app.",
    email: sent ? `We sent a 6-digit code to ${ask.email}.` : `We'll send a 6-digit code to ${ask.email}.`,
    backup: "Enter one of the backup codes you saved. Each one works once.",
  }[method];

  return (
    <div className="flex-1 flex flex-col items-center justify-center px-6 py-10">
      <div className="w-full max-w-sm">
        <div className="flex justify-center mb-8">
          <FliqLogo />
        </div>
        <h1 className="text-2xl font-bold text-white text-center">2-step verification</h1>
        <p className="text-muted text-sm text-center mt-1.5">{hint}</p>

        <form
          className="mt-8 flex flex-col gap-4"
          onSubmit={(e) => {
            e.preventDefault();
            send(waitingToSend ? { method } : { method, code });
          }}
        >
          {!waitingToSend && (
            <div>
              <Label htmlFor="code">Code</Label>
              <Input
                key={method}
                id="code"
                autoFocus
                required
                autoComplete="one-time-code"
                inputMode={method === "backup" ? "text" : "numeric"}
                value={code}
                onChange={(e) => setCode(e.target.value)}
                placeholder={method === "backup" ? "abcd-efgh" : "123456"}
              />
            </div>
          )}
          {error && <p className="text-danger text-sm" role="alert">{error}</p>}
          <Button type="submit" size="lg" fullWidth loading={loading}>
            {waitingToSend ? "Send code" : "Log in"}
          </Button>
        </form>

        <div className="mt-6 flex flex-col items-center gap-3 text-sm">
          {method === "email" && sent && (
            <button type="button" className="text-fliq-cyan hover:underline" onClick={() => send({ method: "email" })}>
              Send a new code
            </button>
          )}
          {([...ask.methods, "backup"] as Method[])
            .filter((m) => m !== method)
            .map((m) => (
              <button key={m} type="button" className="text-fliq-cyan hover:underline" onClick={() => choose(m)}>
                {LINKS[m]}
              </button>
            ))}
          <button type="button" className="text-muted hover:text-white" onClick={onBack}>
            Back
          </button>
        </div>
      </div>
    </div>
  );
}
