import Stripe from "stripe";
import { NextResponse } from "next/server";
import { demoDatabase, localDemoEnabled, stripeDemoClient } from "@/lib/stripe-demo";

const MAX_WEBHOOK_BYTES = 1024 * 1024;

async function readWebhookBody(request: Request): Promise<Buffer | null> {
  const length = request.headers.get("content-length");
  if (length && Number(length) > MAX_WEBHOOK_BYTES) return null;
  if (!request.body) return Buffer.alloc(0);
  const reader = request.body.getReader();
  const chunks: Buffer[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > MAX_WEBHOOK_BYTES) {
      await reader.cancel();
      return null;
    }
    chunks.push(Buffer.from(value));
  }
  return Buffer.concat(chunks);
}

export async function POST(request: Request) {
  if (!localDemoEnabled()) return NextResponse.json({ error: "demo_disabled" }, { status: 404 });
  const signingSecret = process.env.STRIPE_WEBHOOK_SECRET;
  const signature = request.headers.get("stripe-signature");
  if (!signature) return NextResponse.json({ error: "missing_signature" }, { status: 400 });
  if (!signingSecret) return NextResponse.json({ error: "test_mode_not_configured" }, { status: 503 });
  let stripe: Stripe;
  try { stripe = stripeDemoClient(); } catch { return NextResponse.json({ error: "test_mode_not_configured" }, { status: 503 }); }
  const raw = await readWebhookBody(request);
  if (!raw) return NextResponse.json({ error: "request_too_large" }, { status: 413 });
  let event: Stripe.Event;
  try { event = stripe.webhooks.constructEvent(raw, signature, signingSecret); }
  catch { return NextResponse.json({ error: "invalid_signature" }, { status: 400 }); }
  if (event.livemode) return NextResponse.json({ error: "live_mode_disabled" }, { status: 400 });

  let paymentId: string;
  let refundId: string | undefined;
  let amount: number;
  let created: number;
  let kind: "payment.succeeded" | "refund.succeeded";
  if (event.type === "payment_intent.succeeded") {
    const payment = event.data.object;
    if (payment.currency !== "usd" || payment.status !== "succeeded") return NextResponse.json({ ignored: true });
    paymentId = payment.id; amount = payment.amount_received; created = payment.created; kind = "payment.succeeded";
  } else if (event.type === "refund.created" || event.type === "refund.updated") {
    const refund = event.data.object;
    if (refund.status !== "succeeded" || refund.currency !== "usd") return NextResponse.json({ ignored: true });
    paymentId = typeof refund.payment_intent === "string" ? refund.payment_intent : refund.payment_intent?.id ?? "";
    if (!paymentId) return NextResponse.json({ error: "missing_payment_intent" }, { status: 503 });
    refundId = refund.id; amount = refund.amount; created = refund.created; kind = "refund.succeeded";
  } else return NextResponse.json({ ignored: true });

  const normalized = {
    source: "stripe_test", external_event_id: event.id, event_type: kind,
    occurred_at: new Date(created * 1000).toISOString(),
    data: { external_payment_id: paymentId, ...(refundId ? { external_refund_id: refundId } : {}), amount_minor: amount, currency: "USD" },
  };
  try {
    const { data, error } = await demoDatabase().rpc("enqueue_stripe_demo_event", { p_event: normalized });
    if (error || !data?.[0] || data[0].disposition === "conflict") return NextResponse.json({ error: "intake_failed" }, { status: 503 });
    if (data[0].disposition === "queued" && process.env.RF_WAKE_URL && process.env.RF_WAKE_TOKEN) {
      try {
        await fetch(process.env.RF_WAKE_URL, { method: "POST", headers: { "Content-Type": "application/json", "X-RevenueFlow-Token": process.env.RF_WAKE_TOKEN }, body: JSON.stringify({ reason: "wake" }), signal: AbortSignal.timeout(2000) });
      } catch { /* The scheduled worker will find the event. */ }
    }
    return NextResponse.json({ accepted: true });
  } catch { return NextResponse.json({ error: "intake_unavailable" }, { status: 503 }); }
}
