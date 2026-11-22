"use client";

import { Bar, BarChart, CartesianGrid, Legend, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";

type Month = { month_start: string; gross_minor: string; refund_minor: string };
function toDollars(value: string): number {
  if (!/^\d+$/.test(value)) throw new Error("Invalid amount");
  const cents = BigInt(value);
  if (cents > BigInt("1000000000000")) throw new RangeError("Amount outside supported chart range");
  return Number(cents) / 100;
}
export function MonthlyChart({ months }: { months: Month[] }) {
  if (!months.length) return <p className="mt-6">No monthly activity yet.</p>;
  const data = months.map((m) => ({ month: m.month_start.slice(0, 7), gross: toDollars(m.gross_minor), refunds: toDollars(m.refund_minor) }));
  return <section className="mt-8 rounded-lg border border-slate-200 bg-white p-4">
    <h2 className="font-semibold">Monthly payment activity (USD)</h2>
    <p className="text-sm text-slate-600">Refunds are grouped by the month they occurred.</p>
    <div className="mt-4 h-72" aria-label="Monthly gross and refunds chart">
      <ResponsiveContainer width="100%" height="100%"><BarChart data={data}>
        <CartesianGrid strokeDasharray="3 3" /><XAxis dataKey="month" /><YAxis />
        <Tooltip /><Legend /><Bar dataKey="gross" fill="#1d4ed8" name="Gross" />
        <Bar dataKey="refunds" fill="#b45309" name="Refunds" />
      </BarChart></ResponsiveContainer>
    </div>
    <table className="mt-4 w-full text-left text-sm"><caption>Monthly amounts in USD</caption>
      <thead><tr><th>Month</th><th>Gross</th><th>Refunds</th></tr></thead>
      <tbody>{data.map((row) => <tr key={row.month}><td>{row.month}</td><td>${row.gross.toFixed(2)}</td><td>${row.refunds.toFixed(2)}</td></tr>)}</tbody>
    </table>
  </section>;
}
