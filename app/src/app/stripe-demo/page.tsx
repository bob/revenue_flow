import { connection } from "next/server";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { StripeDemoRefresh } from "@/components/stripe-demo-refresh";
import { demoDatabase, localDemoEnabled, STRIPE_DEMO_WORKSPACE } from "@/lib/stripe-demo";

type Payment = { id: string; external_payment_id: string; amount_minor: number };
type Refund = { payment_id: string; amount_minor: number };
type Event = { id: string; event_type: string; status: string; received_at: string; attempt_count: number };

export default function StripeDemoPage() {
  return <Suspense fallback={<p>Loading Stripe demo…</p>}><StripeDemoContent /></Suspense>;
}

async function StripeDemoContent() {
  await connection();
  if (!localDemoEnabled()) notFound();
  const db = demoDatabase();
  const [paymentResult, refundResult, eventResult] = await Promise.all([
    db.from("payments").select("id,external_payment_id,amount_minor").eq("workspace_id", STRIPE_DEMO_WORKSPACE).eq("source", "stripe_test").order("occurred_at", { ascending: false }).limit(100),
    db.from("refunds").select("payment_id,amount_minor").eq("workspace_id", STRIPE_DEMO_WORKSPACE).eq("source", "stripe_test").limit(1000),
    db.from("event_inbox").select("id,event_type,status,received_at,attempt_count").eq("workspace_id", STRIPE_DEMO_WORKSPACE).eq("source", "stripe_test").order("received_at", { ascending: false }).limit(20),
  ]);
  if (paymentResult.error || refundResult.error || eventResult.error) return <p role="alert">Could not load the local Stripe demo. Check the local database.</p>;
  const payments = (paymentResult.data ?? []) as Payment[];
  const refunds = (refundResult.data ?? []) as Refund[];
  const events = (eventResult.data ?? []) as Event[];
  const gross = payments.reduce((sum, p) => sum + Number(p.amount_minor), 0);
  const returned = refunds.reduce((sum, r) => sum + Number(r.amount_minor), 0);
  const money = (n: number) => `$${(n / 100).toFixed(2)}`;
  return <section>
    <h1 className="text-2xl font-semibold">Stripe → n8n demo</h1>
    <p className="mt-2">Create test payments and refunds in Stripe Dashboard. Signed USD sandbox events are processed by n8n and shown here. No real money moves.</p>
    <p className="mt-3 font-medium">Gross {money(gross)} · Refunds {money(returned)} · Net {money(gross - returned)}</p>
    <StripeDemoRefresh />
    <h2 className="mt-6 text-xl font-semibold">Payments from Stripe sandbox</h2>
    {!payments.length ? <p className="mt-2">No payments received yet.</p> : <ul className="mt-2 space-y-2">{payments.map(payment => <li key={payment.id} className="rounded border bg-white p-3">
      <code className="break-all text-sm">{payment.external_payment_id}</code> · {money(Number(payment.amount_minor))} · refunded {money(refunds.filter(r => r.payment_id === payment.id).reduce((sum, r) => sum + Number(r.amount_minor), 0))}
    </li>)}</ul>}
    <h2 className="mt-8 text-xl font-semibold">Stripe events processed by n8n</h2>
    {!events.length ? <p className="mt-2">No events yet.</p> : <ul className="mt-2 space-y-2">{events.map(event => <li key={event.id} className="rounded border bg-white p-3">{event.event_type} · <strong>{event.status}</strong> · attempts {event.attempt_count}</li>)}</ul>}
    <p className="mt-4 text-sm">The dashboard refreshes every few seconds. Open the RevenueFlow processing workflow in n8n to inspect its execution.</p>
  </section>;
}
