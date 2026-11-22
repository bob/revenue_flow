import { NextResponse } from "next/server";
import { stripeDemoClient, validDemoRequest } from "@/lib/stripe-demo";

export async function POST(request: Request) {
  if (!validDemoRequest(request)) return NextResponse.json({ error: "demo_not_available" }, { status: 403 });
  try {
    const payment = await stripeDemoClient().paymentIntents.create({
      amount: 25000, currency: "usd", payment_method: "pm_card_visa", confirm: true,
      automatic_payment_methods: { enabled: true, allow_redirects: "never" },
      metadata: { revenueflow_demo: "1" },
    });
    return NextResponse.json({ status: payment.status });
  } catch { return NextResponse.json({ error: "test_payment_failed" }, { status: 502 }); }
}
