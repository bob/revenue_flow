import { connection } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { formatUsd } from "@/lib/money";
import { LiveRefresh } from "@/components/live-refresh";
import { MonthlyChart } from "@/components/monthly-chart";

function dollars(value: string): string {
  if (!/^-?\d+$/.test(value)) throw new Error("Invalid integer amount");
  const cents = BigInt(value);
  const limit = BigInt("1000000000000");
  if (cents > limit || cents < -limit) throw new RangeError("Amount outside supported display range");
  return formatUsd(Number(cents));
}

export async function RevenueMetrics() {
  await connection();
  const db = await createClient();
  const { data: auth, error: authError } = await db.auth.getUser();
  if (authError || !auth.user) return <p>Sign in to view your demo totals.</p>;
  const { data: member, error: memberError } = await db.from("workspace_members")
    .select("workspace_id").eq("user_id", auth.user.id).order("created_at").limit(1).maybeSingle();
  if (memberError) return <p role="alert">Could not load the workspace.</p>;
  if (!member) return <p>Start your demo to create a workspace.</p>;
  const [summary, monthly] = await Promise.all([
    db.rpc("get_dashboard_totals", { p_workspace_id: member.workspace_id }),
    db.rpc("get_monthly_totals", { p_workspace_id: member.workspace_id }),
  ]);
  if (summary.error || monthly.error || !summary.data?.[0]) return <p role="alert">Could not load totals.</p>;
  const totals = summary.data[0];
  const cards = [
    { label: "Gross collected", value: dollars(totals.gross_minor) },
    { label: "Refunds", value: dollars(totals.refund_minor) },
    { label: "Net collected", value: dollars(totals.net_minor) },
    { label: "Successful payments", value: totals.payment_count },
  ];
  return <>
    <LiveRefresh workspaceId={member.workspace_id} />
    <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">{cards.map((card) =>
      <article key={card.label} className="rounded-lg border border-slate-200 bg-white p-4">
        <h2 className="text-sm font-medium text-slate-600">{card.label}</h2>
        <p className="mt-2 text-2xl font-semibold">{card.value}</p>
      </article>)}</div>
    <MonthlyChart months={monthly.data ?? []} />
  </>;
}
