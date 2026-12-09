"use client";

import { useEffect, useState } from "react";
import { CheckCircle2, CircleDashed, AlertTriangle, ExternalLink } from "lucide-react";
import { Button } from "@/components/ui/Button";
import { Skeleton } from "@/components/ui/Skeleton";
import { ErrorState } from "@/components/ui/ErrorState";
import { cn } from "@/lib/utils";

interface Service {
  id: string;
  name: string;
  unlocks: string;
  required: string[];
  optional?: string[];
  setupUrl: string;
  steps: string[];
  cost: string;
  status: { state: "ready" | "partial" | "off"; missing: string[]; wrong: string[] };
}

const STATE = {
  ready: { label: "On", icon: CheckCircle2, cls: "text-success" },
  partial: { label: "Partly set up", icon: AlertTriangle, cls: "text-warning" },
  off: { label: "Off", icon: CircleDashed, cls: "text-muted" },
} as const;

export default function AdminServicesPage() {
  const [services, setServices] = useState<Service[] | null>(null);
  const [error, setError] = useState(false);
  const [testing, setTesting] = useState<string | null>(null);
  const [results, setResults] = useState<Record<string, { ok: boolean; message: string }>>({});

  function load() {
    setError(false);
    fetch("/api/admin/services")
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then((d) => setServices(d.services))
      .catch(() => setError(true));
  }
  useEffect(load, []);

  async function test(id: string) {
    setTesting(id);
    const res = await fetch("/api/admin/services/test", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ id }),
    }).catch(() => null);
    const data = await res?.json().catch(() => null);
    setResults((r) => ({ ...r, [id]: data ?? { ok: false, message: "Couldn't run the check." } }));
    setTesting(null);
  }

  return (
    <div className="p-4 sm:p-6 max-w-3xl mx-auto">
      <h1 className="text-white text-2xl font-bold mb-1">Services</h1>
      <p className="text-muted text-sm mb-6">
        Outside services Fliq can use. Add the listed settings in Vercel → your project → Settings → Environment Variables, then
        redeploy. Values are never shown here, only whether they&apos;re set.
      </p>
      {error && <ErrorState title="Couldn't load services" onRetry={load} />}
      {!services && !error && <Skeleton className="h-40 w-full rounded-2xl" />}
      <div className="flex flex-col gap-3">
        {services?.map((s) => {
          const st = STATE[s.status.state];
          const result = results[s.id];
          return (
            <section key={s.id} className="rounded-2xl border border-border bg-white/[0.02] p-4">
              <div className="flex items-start justify-between gap-3">
                <div>
                  <h2 className="text-white font-semibold">{s.name}</h2>
                  <p className="text-muted text-sm">{s.unlocks}</p>
                </div>
                <span className={cn("flex items-center gap-1 text-xs font-semibold shrink-0", st.cls)}>
                  <st.icon size={14} /> {st.label}
                </span>
              </div>
              {s.status.state !== "ready" && (
                <div className="mt-3 text-sm">
                  <ol className="list-decimal pl-5 space-y-1 text-white/80">
                    {s.steps.map((step) => (
                      <li key={step}>{step}</li>
                    ))}
                  </ol>
                  <p className="text-muted text-xs mt-2">
                    Still needed: {[...s.status.missing, ...s.status.wrong].map((k) => <code key={k} className="mr-1.5 text-white/80">{k}</code>)}
                  </p>
                </div>
              )}
              <div className="mt-3 flex flex-wrap items-center gap-3 text-xs">
                <span className="text-muted">Cost: {s.cost}</span>
                <a href={s.setupUrl} target="_blank" rel="noreferrer" className="text-fliq-magenta flex items-center gap-1">
                  Open setup page <ExternalLink size={12} />
                </a>
                {s.status.state === "ready" && (
                  <Button size="sm" variant="secondary" onClick={() => test(s.id)} disabled={testing === s.id}>
                    {testing === s.id ? "Checking..." : "Check it works"}
                  </Button>
                )}
              </div>
              {result && <p className={cn("mt-2 text-xs", result.ok ? "text-success" : "text-danger")}>{result.message}</p>}
            </section>
          );
        })}
      </div>
    </div>
  );
}
