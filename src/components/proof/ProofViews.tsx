import Link from "next/link";

// Read-only views for FLIQ PROOF's public pages (check a code, open a
// share link). Server components: no state, no scripts.

export interface ProofPerson { username: string; displayName: string; avatarUrl: string | null; isVerified?: boolean }
export interface ProofCredential {
  id: string;
  kind: string;
  title: string;
  detail: string | null;
  issuer: string;
  code: string;
  status: string;
  statusText: string;
  issuedAt: string | null;
  expiresAt: string | null;
  vouchedBy: { user: ProofPerson; relation: string; note: string | null }[];
}

const KIND_LABEL: Record<string, string> = { skill: "Skill", project: "Project", achievement: "Achievement" };
const ISSUER_LABEL: Record<string, string> = {
  peer: "Vouched for by people they worked with",
  system: "Given by FLIQ from their activity",
  team: "Given by the FLIQ team",
};
const day = (iso: string | null) =>
  iso ? new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : null;

export function PersonRow({ person, note }: { person: ProofPerson; note?: string }) {
  return (
    <Link href={`/profile/${person.username}`} className="flex items-center gap-3">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={person.avatarUrl || "/icon.svg"} alt="" className="w-10 h-10 rounded-full object-cover bg-surface-2" />
      <div className="min-w-0">
        <p className="text-white text-sm font-semibold truncate">{person.displayName}</p>
        <p className="text-muted-2 text-xs truncate">@{person.username}{note ? ` · ${note}` : ""}</p>
      </div>
    </Link>
  );
}

export function CredentialCard({ c }: { c: ProofCredential }) {
  const good = c.status === "active";
  return (
    <div className="rounded-2xl border border-border bg-surface-2 p-4">
      <div className="flex items-center justify-between gap-2 mb-1">
        <span className="text-[11px] font-semibold uppercase tracking-wider text-fliq-cyan">{KIND_LABEL[c.kind] ?? c.kind}</span>
        <span className={`text-[11px] font-semibold ${good ? "text-success" : "text-danger"}`}>{good ? "✓ " : ""}{c.statusText}</span>
      </div>
      <p className="text-white font-bold">{c.title}</p>
      {c.detail && <p className="text-muted text-sm mt-0.5">{c.detail}</p>}
      <p className="text-muted-2 text-xs mt-2">{ISSUER_LABEL[c.issuer] ?? c.issuer}</p>
      {c.vouchedBy.length > 0 && (
        <p className="text-muted-2 text-xs mt-1">Vouched for by {c.vouchedBy.map((v) => `@${v.user.username}`).join(", ")}</p>
      )}
      <p className="text-muted-2 text-xs mt-1">
        {c.issuedAt && <>Issued {day(c.issuedAt)}</>}
        {c.expiresAt && <> · Expires {day(c.expiresAt)}</>}
        {" · "}
        <Link href={`/proof/v/${c.code}`} className="text-fliq-cyan">Check code {c.code}</Link>
      </p>
    </div>
  );
}

export function ProofMessage({ title, text }: { title: string; text: string }) {
  return (
    <div className="px-4 py-10 text-center">
      <p className="text-white text-lg font-bold">{title}</p>
      <p className="text-muted text-sm mt-1">{text}</p>
    </div>
  );
}
