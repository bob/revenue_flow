import { connection } from "next/server";
import { LiveRefresh } from "@/components/live-refresh";
import { dashboardContext, displayAmount, lisbonTime } from "@/lib/dashboard";

type Event = { event_id: string; event_type: string; external_event_id: string; external_payment_id: string; amount_minor: string; status: string; received_at: string; attempt_count: number; refund_status: string | null };
type Attempt = { event_id: string; attempt_number: number; started_at: string; finished_at: string | null; outcome: string };
type Delivery = { id: string; event_id: string; outcome: string; created_at: string };

export default async function ActivityPage() {
  await connection();
  const context = await dashboardContext();
  if (context.state === "forbidden") return <p>Access to the Stripe workspace is required.</p>;
  if (context.state === "error") return <p role="alert">Could not load workspace.</p>;
  const { db, workspaceId } = context;
  const [events, attempts, deliveries, heartbeat] = await Promise.all([
    db.rpc("get_stripe_activity", { p_workspace_id: workspaceId }),
    db.rpc("get_demo_attempts", { p_workspace_id: workspaceId }),
    db.from("delivery_actions").select("id,event_id,outcome,created_at").eq("workspace_id",workspaceId).order("created_at",{ascending:false}).order("id",{ascending:false}).limit(100),
    db.rpc("get_recovery_health", { p_workspace_id: workspaceId }),
  ]);
  if (events.error || attempts.error || deliveries.error || heartbeat.error) return <p role="alert">Could not load activity.</p>;
  const health = heartbeat.data?.[0] as { checked_at: string | null; fresh: boolean | null } | undefined;
  const recentEvents = (events.data ?? []) as Event[];
  const eventRefs = new Map(recentEvents.map(event => [event.event_id, event.external_event_id]));
  const time = health?.checked_at;
  const fresh = health?.fresh;
  return <section>
    <h1 className="text-2xl font-semibold">Automation Activity</h1>
    <LiveRefresh workspaceId={workspaceId} realtime={context.realtime} />
    <p className="mt-2">Recovery schedule: {time ? `${fresh ? "fresh" : "stale"} · last successful check ${lisbonTime(time)} Lisbon` : "no successful check recorded"}.</p>
    <h2 className="mt-6 text-xl font-semibold">Recent events</h2>
    {!recentEvents.length ? <p>No events yet.</p> : <ul className="mt-2 space-y-2">{recentEvents.map(event =>
      <li key={event.event_id} className="rounded border bg-white p-3"><span className="font-medium">{event.event_type} · {displayAmount(event.amount_minor)}</span>
        {event.refund_status && <span> · refund {event.refund_status}</span>} · {event.status} · attempts: {event.attempt_count} · {lisbonTime(event.received_at)} Lisbon <span className="break-all text-sm text-slate-600">· {event.external_payment_id} · {event.external_event_id}</span></li>)}</ul>}
    <h2 className="mt-6 text-xl font-semibold">Delivery actions</h2>
    {!deliveries.data?.length ? <p>No delivery actions yet.</p> : <ul className="mt-2 space-y-2">{(deliveries.data as Delivery[]).map(item =>
      <li key={item.id} className="rounded border bg-white p-3">{item.outcome} · {lisbonTime(item.created_at)} Lisbon <span className="break-all text-sm text-slate-600">· event {eventRefs.get(item.event_id) ?? item.event_id}</span></li>)}</ul>}
    <h2 className="mt-6 text-xl font-semibold">Processing attempts</h2>
    {!attempts.data?.length ? <p>No attempts yet.</p> : <ul className="mt-2 space-y-2">{(attempts.data as Attempt[]).map(item =>
      <li key={`${item.event_id}-${item.attempt_number}`} className="rounded border bg-white p-3">Attempt {item.attempt_number}: {item.outcome} · {lisbonTime(item.started_at)} Lisbon <span className="break-all text-sm text-slate-600">· event {eventRefs.get(item.event_id) ?? item.event_id}</span></li>)}</ul>}
  </section>;
}
