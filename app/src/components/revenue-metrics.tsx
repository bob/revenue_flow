import { connection } from "next/server";
import Link from "next/link";
import { dashboardContext, displayAmount, type TimelineRow } from "@/lib/dashboard";
import { Timeline } from "@/components/timeline";
import { LiveRefresh } from "@/components/live-refresh";
import { ClearOperationsButton } from "@/components/clear-operations-button";
import { MonthlyChart } from "@/components/monthly-chart";

export async function RevenueMetrics() {
  await connection();
  const context = await dashboardContext();
  if (context.state === "error") return <p role="alert">Could not load the workspace.</p>;
  if (context.state === "forbidden") return <p>Access to the Stripe workspace is required.</p>;
  const { db, workspaceId, realtime } = context;
  const [summary, monthly, recent, workspace] = await Promise.all([
    db.rpc("get_dashboard_totals", { p_workspace_id: workspaceId }),
    db.rpc("get_monthly_totals", { p_workspace_id: workspaceId }),
    db.rpc("get_transaction_timeline", { p_workspace_id: workspaceId }).limit(5),
    context.canClear ? db.from("workspaces").select("generation").eq("id", workspaceId).single() : null,
  ]);
  if (summary.error || monthly.error || recent.error || !summary.data?.[0]) return <p role="alert">Could not load totals.</p>;
  const totals = summary.data[0];
  const cards = [
    { label: "Gross collected", value: displayAmount(totals.gross_minor) },
    { label: "Refunds", value: displayAmount(totals.refund_minor) },
    { label: "Net collected", value: displayAmount(totals.net_minor) },
    { label: "Successful payments", value: totals.payment_count },
  ];
  return <>
    <LiveRefresh workspaceId={workspaceId} realtime={realtime} />
    <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">{cards.map((card) =>
      <article key={card.label} className="rounded-lg border border-slate-200 bg-white p-4">
        <h2 className="text-sm font-medium text-slate-600">{card.label}</h2>
        <p className="mt-2 text-2xl font-semibold">{card.value}</p>
      </article>)}</div>
    <h2 className="mt-6 text-xl font-semibold">Recent transactions</h2>
    <Timeline rows={(recent.data ?? []) as TimelineRow[]} />
    <Link className="mt-3 inline-block text-blue-700 underline" href="/transactions">View all transactions</Link>
    <MonthlyChart months={monthly.data ?? []} />
    {workspace?.data && <ClearOperationsButton generation={workspace.data.generation} />}
    {workspace?.error && <p role="alert">Could not load the demo reset control.</p>}
  </>;
}
