import { getCurrentUser } from "@/lib/auth";
import { proof } from "@/lib/proof-handlers";
import { CredentialCard, PersonRow, ProofMessage, type ProofCredential, type ProofPerson } from "@/components/proof/ProofViews";

// Public check for a FLIQ PROOF credential code: anyone given the code can
// see whether it's real, still valid, and who holds it.
export const dynamic = "force-dynamic";

export default async function VerifyPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const user = await getCurrentUser().catch(() => null);
  const r = await proof("GET", ["verify", code], user ? { id: user.id, isAdmin: user.isAdmin } : null, null);
  const b = r.body as { error?: string; valid?: boolean; statusText?: string; revokedReason?: string | null; holder?: ProofPerson; credential?: ProofCredential };
  if (r.status !== 200) return <ProofMessage title="Not found" text={b.error ?? "No credential has this code."} />;
  if (!b.credential || !b.holder) return <ProofMessage title={b.statusText ?? "Not verified"} text="This credential isn't verified yet." />;
  return (
    <div className="px-4 py-4 flex flex-col gap-4">
      <div className={`rounded-2xl p-4 ${b.valid ? "bg-success/15 border border-success/40" : "bg-danger/15 border border-danger/40"}`}>
        <p className={`text-lg font-bold ${b.valid ? "text-success" : "text-danger"}`}>{b.valid ? "✓ Real and valid" : b.statusText}</p>
        <p className="text-muted text-sm">
          {b.valid ? "FLIQ issued this credential and it hasn't been changed, revoked or expired." : b.revokedReason ?? "This credential doesn't count any more."}
        </p>
      </div>
      <PersonRow person={b.holder} note="holds this credential" />
      <CredentialCard c={b.credential} />
    </div>
  );
}
