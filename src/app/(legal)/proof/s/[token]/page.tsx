import { getCurrentUser } from "@/lib/auth";
import { proof } from "@/lib/proof-handlers";
import { CredentialCard, PersonRow, ProofMessage, type ProofCredential, type ProofPerson } from "@/components/proof/ProofViews";

// A FLIQ PROOF share link: only the credentials its owner picked.
export const dynamic = "force-dynamic";

interface Collab { user: ProofPerson; projects: number; credits: number }

export default async function SharePage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const user = await getCurrentUser().catch(() => null);
  const r = await proof("GET", ["share", token], user ? { id: user.id, isAdmin: user.isAdmin } : null, null);
  const b = r.body as { error?: string; holder?: ProofPerson; label?: string | null; credentials?: ProofCredential[]; noLongerValid?: number; collaborators?: Collab[] | null; expiresAt?: string | null };
  if (r.status !== 200 || !b.holder) return <ProofMessage title="Link not available" text={b.error ?? "This link doesn't exist."} />;
  return (
    <div className="px-4 py-4 flex flex-col gap-4">
      <PersonRow person={b.holder} note="FLIQ PROOF" />
      {b.label && <p className="text-white font-semibold">{b.label}</p>}
      {(b.credentials ?? []).map((c) => (
        <CredentialCard key={c.id} c={c} />
      ))}
      {!!b.noLongerValid && <p className="text-muted-2 text-xs">{b.noLongerValid} shared credential(s) no longer count and are hidden.</p>}
      {b.collaborators && (
        <div className="rounded-2xl border border-border p-4">
          <p className="text-white font-bold mb-3">Worked with</p>
          <div className="flex flex-col gap-3">
            {b.collaborators.length === 0 && <p className="text-muted text-sm">No collaborations yet.</p>}
            {b.collaborators.map((p) => (
              <PersonRow
                key={p.user.username}
                person={p.user}
                note={[p.projects ? `${p.projects} project${p.projects > 1 ? "s" : ""}` : "", p.credits ? `${p.credits} credit${p.credits > 1 ? "s" : ""}` : ""].filter(Boolean).join(", ")}
              />
            ))}
          </div>
        </div>
      )}
      {b.expiresAt && <p className="text-muted-2 text-xs">This link stops working on {new Date(b.expiresAt).toLocaleDateString("en-GB")}.</p>}
    </div>
  );
}
