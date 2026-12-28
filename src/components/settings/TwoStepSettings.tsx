"use client";

import { useEffect, useState } from "react";
import { Button } from "@/components/ui/Button";
import { Input, Label } from "@/components/ui/Input";
import { toast } from "@/store/toast";

type Method = "app" | "email";
type Status = {
  on: boolean;
  methods: Method[];
  backupCodesLeft: number;
  hasPassword: boolean;
  emailAvailable: boolean;
  email: string;
};
type Task = { kind: "add" | "remove"; method: Method } | { kind: "codes" };
type Setup = { method: Method; secret?: string; qr?: string };

const NAMES: Record<Method, string> = { app: "Authenticator app", email: "Email" };

async function post<T>(path: string, body: object): Promise<T> {
  const res = await fetch(`/api/auth/two-step/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || "Something went wrong");
  return data;
}

/** Turning 2-step verification on and off, one method at a time. */
export function TwoStepSettings() {
  const [status, setStatus] = useState<Status | null>(null);
  const [task, setTask] = useState<Task | null>(null);
  const [setup, setSetup] = useState<Setup | null>(null);
  const [codes, setCodes] = useState<string[] | null>(null);
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [loading, setLoading] = useState(false);

  const load = () =>
    fetch("/api/auth/two-step")
      .then((r) => (r.ok ? r.json() : null))
      .then((s) => s && setStatus(s))
      .catch(() => {});
  useEffect(() => {
    load();
  }, []);

  function begin(next: Task | null) {
    setTask(next);
    setSetup(null);
    setPassword("");
    setCode("");
  }

  async function run(step: () => Promise<void>) {
    setLoading(true);
    try {
      await step();
    } catch (err) {
      toast("error", err instanceof Error ? err.message : "Something went wrong");
    } finally {
      setLoading(false);
    }
  }

  const confirm = () =>
    run(async () => {
      if (!task) return;
      if (task.kind === "add") {
        setSetup({ method: task.method, ...(await post<object>("setup", { password, method: task.method })) });
      } else if (task.kind === "remove") {
        setStatus(await post<Status>("disable", { password, method: task.method }));
        begin(null);
      } else {
        setCodes((await post<{ backupCodes: string[] }>("backup-codes", { password })).backupCodes);
        begin(null);
        await load();
      }
    });

  const enable = () =>
    run(async () => {
      if (!setup) return;
      const done = await post<{ backupCodes: string[] | null }>("enable", { method: setup.method, code });
      toast("success", `${NAMES[setup.method]} is on`);
      if (done.backupCodes) setCodes(done.backupCodes);
      begin(null);
      await load();
    });

  if (!status) return null;
  const methods: Method[] = status.emailAvailable || status.methods.includes("email") ? ["app", "email"] : ["app"];

  return (
    <section className="px-4 mt-10 pb-10 flex flex-col gap-4">
      <div>
        <h2 className="text-white font-bold">2-step verification {status.on && <span className="text-success text-sm font-semibold">On</span>}</h2>
        <p className="text-muted text-sm mt-1">Asks for a code after your password, so a stolen password isn&apos;t enough to get in.</p>
      </div>

      {!status.hasPassword ? (
        <p className="text-muted text-sm">You sign in with Google or Apple, which have their own 2-step verification. Turn it on there.</p>
      ) : (
        methods.map((m) => {
          const on = status.methods.includes(m);
          return (
            <div key={m} className="flex items-center justify-between gap-3">
              <div>
                <p className="text-white text-sm font-medium">{NAMES[m]}</p>
                <p className="text-muted text-xs">{m === "email" ? status.email : "Google Authenticator, Authy and others"}</p>
              </div>
              <Button size="sm" variant={on ? "outline" : "secondary"} onClick={() => begin({ kind: on ? "remove" : "add", method: m })}>
                {on ? "Turn off" : "Turn on"}
              </Button>
            </div>
          );
        })
      )}

      {status.on && (
        <div className="flex items-center justify-between gap-3">
          <div>
            <p className="text-white text-sm font-medium">Backup codes</p>
            <p className="text-muted text-xs">{status.backupCodesLeft} left</p>
          </div>
          <Button size="sm" variant="outline" onClick={() => begin({ kind: "codes" })}>
            Get new codes
          </Button>
        </div>
      )}

      {task && !setup && (
        <form
          className="flex flex-col gap-3"
          onSubmit={(e) => {
            e.preventDefault();
            confirm();
          }}
        >
          <div>
            <Label htmlFor="two-step-password">Your password</Label>
            <Input id="two-step-password" type="password" autoComplete="current-password" autoFocus required value={password} onChange={(e) => setPassword(e.target.value)} />
          </div>
          <Button type="submit" loading={loading}>Continue</Button>
        </form>
      )}

      {setup && (
        <form
          className="flex flex-col gap-3"
          onSubmit={(e) => {
            e.preventDefault();
            enable();
          }}
        >
          {setup.method === "app" ? (
            <>
              <p className="text-muted text-sm">Scan this with your authenticator app, or type in the key.</p>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={setup.qr} alt="QR code for your authenticator app" width={180} height={180} className="rounded-lg self-center" />
              <code className="text-white text-sm text-center break-all">{setup.secret}</code>
            </>
          ) : (
            <p className="text-muted text-sm">We sent a 6-digit code to {status.email}.</p>
          )}
          <div>
            <Label htmlFor="two-step-code">6-digit code</Label>
            <Input id="two-step-code" inputMode="numeric" autoComplete="one-time-code" required value={code} onChange={(e) => setCode(e.target.value)} placeholder="123456" />
          </div>
          <Button type="submit" loading={loading}>Turn on</Button>
        </form>
      )}

      {codes && (
        <div className="rounded-xl border border-border p-4" role="status">
          <p className="text-white text-sm font-semibold">Save these backup codes</p>
          <p className="text-muted text-xs mt-1">Each one signs you in once if you lose your phone. You won&apos;t see them again.</p>
          <div className="grid grid-cols-2 gap-2 mt-3 text-white text-sm font-mono text-center">
            {codes.map((c) => (
              <span key={c}>{c}</span>
            ))}
          </div>
          <Button size="sm" variant="outline" className="mt-4" fullWidth onClick={() => setCodes(null)}>
            I&apos;ve saved them
          </Button>
        </div>
      )}
    </section>
  );
}
