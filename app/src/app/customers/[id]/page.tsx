import Link from "next/link";
import { connection } from "next/server";
import { LiveRefresh } from "@/components/live-refresh";
import { Timeline } from "@/components/timeline";
import { dashboardContext, type TimelineRow } from "@/lib/dashboard";

export default async function CustomerPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ page?: string | string[] }> }) {
  await connection();
  const { id } = await params;
  const pageText = (await searchParams).page ?? "1";
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) return <p>Customer not found.</p>;
  if (typeof pageText !== "string" || !/^[1-9]\d*$/.test(pageText) || Number(pageText) > 400) return <p role="alert">Invalid page number.</p>;
  const page = Number(pageText);
  const context = await dashboardContext();
  if (context.state === "signed-out") return <p>Sign in to view customers.</p>;
  if (context.state === "no-workspace") return <p>Start your demo first.</p>;
  if (context.state === "error") return <p role="alert">Could not load the workspace.</p>;
  const { db, workspaceId } = context;
  const { data: customer, error } = await db.from("customers").select("id,name,email")
    .eq("workspace_id", workspaceId).eq("id", id).maybeSingle();
  if (error) return <p role="alert">Could not load customer.</p>;
  if (!customer) return <p>Customer not found.</p>;
  const history = await db.rpc("get_transaction_timeline", {
    p_workspace_id: workspaceId, p_customer_id: id, p_page: page,
  });
  if (history.error) return <p role="alert">Could not load customer history.</p>;
  const rows = (history.data ?? []) as TimelineRow[];
  return <section>
    <Link href="/customers" className="text-blue-700 underline">← Customers</Link>
    <h1 className="mt-4 text-2xl font-semibold">{customer.name}</h1>
    {customer.email && <p>{customer.email}</p>}
    <LiveRefresh workspaceId={workspaceId} />
    <h2 className="mt-6 text-xl font-semibold">Payment and refund history</h2>
    <Timeline rows={rows.slice(0,25)} />
    <nav aria-label="Customer history pages" className="mt-4 flex gap-4">
      {page > 1 ? <Link className="text-blue-700 underline" href={`/customers/${id}?page=${page-1}`}>Previous</Link> : <span aria-disabled="true">Previous</span>}
      <span>Page {page}</span>
      {rows.length > 25 && page < 400 ? <Link className="text-blue-700 underline" href={`/customers/${id}?page=${page+1}`}>Next</Link> : <span aria-disabled="true">Next</span>}
    </nav>
  </section>;
}
