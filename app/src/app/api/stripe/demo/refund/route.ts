import { NextResponse } from "next/server";
import { demoDatabase, STRIPE_DEMO_WORKSPACE, stripeDemoClient, validDemoRequest } from "@/lib/stripe-demo";

export async function POST(request: Request) {
  if (!validDemoRequest(request)) return NextResponse.json({ error: "demo_not_available" }, { status: 403 });
  let paymentId: unknown;
  try { paymentId = (await request.json()).paymentId; } catch { return NextResponse.json({ error: "invalid_request" }, { status: 400 }); }
  if (typeof paymentId !== "string" || !/^pi_[A-Za-z0-9]+$/.test(paymentId)) return NextResponse.json({ error: "invalid_payment" }, { status: 400 });
  try {
    const { data, error } = await demoDatabase().from("payments").select("id").eq("workspace_id", STRIPE_DEMO_WORKSPACE).eq("source", "stripe_test").eq("external_payment_id", paymentId).maybeSingle();
    if (error || !data) return NextResponse.json({ error: "payment_not_found" }, { status: 404 });
    const stripe = stripeDemoClient();
    const payment = await stripe.paymentIntents.retrieve(paymentId);
    if (payment.livemode || payment.metadata.revenueflow_demo !== "1") return NextResponse.json({ error: "invalid_payment" }, { status: 400 });
    const refund = await stripe.refunds.create({ payment_intent: paymentId, amount: 5000 });
    return NextResponse.json({ status: refund.status });
  } catch { return NextResponse.json({ error: "test_refund_failed" }, { status: 502 }); }
}
