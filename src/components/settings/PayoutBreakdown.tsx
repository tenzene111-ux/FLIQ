import { formatMoney, WITHHOLDING_FROM_CENTS, WITHHOLDING_TAX_PERCENT } from "@/lib/money-rules";
import type { PayoutBreakdownData } from "@/components/settings/useMonetization";

/** What a host receives after the bank fee and tax, shown before they cash out. */
export function PayoutBreakdown({ data }: { data: PayoutBreakdownData }) {
  if (data.grossCents <= 0) return null;
  const rows = [
    ["Your diamonds", formatMoney(data.grossCents)],
    ["Bank fee", `- ${formatMoney(data.bankFeeCents)}`],
    [`Tax (${WITHHOLDING_TAX_PERCENT}%)`, data.taxCents > 0 ? `- ${formatMoney(data.taxCents)}` : "None"],
  ];
  return (
    <div className="rounded-2xl border border-border p-4 text-sm">
      <h2 className="text-white font-semibold mb-2">If you cash out now</h2>
      {rows.map(([label, value]) => (
        <p key={label} className="flex justify-between py-1 text-muted">
          <span>{label}</span>
          <span>{value}</span>
        </p>
      ))}
      <p className="flex justify-between pt-2 mt-1 border-t border-border text-white font-semibold">
        <span>You receive</span>
        <span>{formatMoney(data.netCents)}</span>
      </p>
      <p className="text-muted-2 text-xs mt-2">
        You pay the bank fee and tax. Tax is taken from cash-outs of {formatMoney(WITHHOLDING_FROM_CENTS)} or more. The bank
        and the tax office can change these.
      </p>
    </div>
  );
}
