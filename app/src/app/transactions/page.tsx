import Link from "next/link";
import { connection } from "next/server";
import { LiveRefresh } from "@/components/live-refresh";
import { Timeline } from "@/components/timeline";
import { dashboardContext, type TimelineRow } from "@/lib/dashboard";

type Search = { type?: string | string[]; status?: string | string[]; start?: string | string[]; end?: string | string[]; page?: string | string[] };
function validDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.valueOf()) && date.toISOString().slice(0, 10) === value;
}

export default async function TransactionsPage({ searchParams }: { searchParams: Promise<Search> }) {
  await connection();
  const s = await searchParams;
  const type = s.type ?? "all", status = s.status ?? "all", start = s.start ?? "", end = s.end ?? "", pageText = s.page ?? "1";
  if (typeof type !== "string" || typeof status !== "string" || typeof start !== "string" || typeof end !== "string" || typeof pageText !== "string" ||
      !["all", "payment", "refund"].includes(type) || !["all", "succeeded", "failed"].includes(status) ||
      (start !== "" && !validDate(start)) || (end !== "" && !validDate(end)) || (start && end && start > end) ||
      !/^[1-9]\d*$/.test(pageText) || Number(pageText) > 400) {
    return <section><h1>Transactions</h1><p role="alert">Invalid filters. <Link className="underline" href="/transactions">Clear filters</Link>.</p></section>;
  }
  const page = Number(pageText);
  const filters: { type: string; status: string; start: string; end: string } = { type, status, start, end };
  const context = await dashboardContext();
  if (context.state === "signed-out") return <p>Sign in to view transactions.</p>;
  if (context.state === "no-workspace") return <p>Start your demo first.</p>;
  if (context.state === "error") return <p role="alert">Could not load workspace.</p>;
  const { db, workspaceId } = context;
  const { data, error } = await db.rpc("get_transaction_timeline", {
    p_workspace_id: workspaceId, p_type: type, p_status: status,
    p_start: start || null, p_end: end || null, p_page: page,
  });
  if (error) return <p role="alert">Could not load transactions.</p>;
  const rows = (data ?? []) as TimelineRow[];
  function pageUrl(n: number) {
    const query = new URLSearchParams({ type: filters.type, status: filters.status, page: String(n) });
    if (filters.start) query.set("start", filters.start);
    if (filters.end) query.set("end", filters.end);
    return `/transactions?${query}`;
  }
  return <section>
    <h1 className="text-2xl font-semibold">Transactions</h1>
    <p className="mt-2">Payments and refunds, ordered by their own occurrence date. Dates use Lisbon time.</p>
    <LiveRefresh workspaceId={workspaceId} />
    <form className="mt-4 flex flex-wrap items-end gap-3" action="/transactions">
      <label>Type <select className="block rounded border p-2" name="type" defaultValue={type}><option value="all">All</option><option value="payment">Payments</option><option value="refund">Refunds</option></select></label>
      <label>Payment status <select className="block rounded border p-2" name="status" defaultValue={status}><option value="all">All</option><option value="succeeded">Succeeded</option><option value="failed">Failed</option></select></label>
      <label>From <input className="block rounded border p-2" type="date" name="start" defaultValue={start} /></label>
      <label>To <input className="block rounded border p-2" type="date" name="end" defaultValue={end} /></label>
      <button className="rounded border px-3 py-2" type="submit">Apply filters</button>
      <Link className="text-blue-700 underline" href="/transactions">Clear</Link>
    </form>
    {status !== "all" && <p className="mt-2 text-sm">Payment status filters exclude refund rows.</p>}
    <Timeline rows={rows.slice(0,25)} />
    <nav aria-label="Transaction pages" className="mt-4 flex gap-4">
      {page > 1 ? <Link className="text-blue-700 underline" href={pageUrl(page-1)}>Previous</Link> : <span aria-disabled="true">Previous</span>}
      <span>Page {page}</span>
      {rows.length > 25 && page < 400 ? <Link className="text-blue-700 underline" href={pageUrl(page+1)}>Next</Link> : <span aria-disabled="true">Next</span>}
    </nav>
  </section>;
}
