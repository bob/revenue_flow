import { displayAmount, lisbonTime, type TimelineRow } from "@/lib/dashboard";

export function Timeline({ rows }: { rows: TimelineRow[] }) {
  if (!rows.length) return <p className="mt-4">No transactions found.</p>;
  return <ul className="mt-4 space-y-2">{rows.map((row) =>
    <li key={`${row.row_type}-${row.row_id}`} className="rounded border bg-white p-3">
      <span className="font-semibold">{row.row_type === "refund" ? "Refund" : "Payment"}</span>
      {" · "}{row.row_type === "refund" && row.status === "succeeded" ? "−" : ""}{displayAmount(row.amount_minor)}
      {" · "}{row.status}{" · "}<time dateTime={row.occurred_at}>{lisbonTime(row.occurred_at)} Lisbon</time>
      <div className="break-all text-sm text-slate-600">{row.external_id}
        {row.row_type === "refund" && <> · payment {row.external_payment_id}</>}
      </div>
    </li>)}</ul>;
}
