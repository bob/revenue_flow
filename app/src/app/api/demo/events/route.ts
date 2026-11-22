import { randomUUID } from "node:crypto";
import { createClient as createAdminClient } from "@supabase/supabase-js";
import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request) {
  const origin = process.env.APP_ORIGIN;
  if (!origin || request.headers.get("origin") !== origin) {
    return NextResponse.json({ error: "invalid_origin" }, { status: 403 });
  }
  if (!request.headers.get("content-type")?.startsWith("application/json")) {
    return NextResponse.json({ error: "invalid_content_type" }, { status: 400 });
  }

  const bodyText = await request.text();
  if (bodyText.length > 1024) return NextResponse.json({ error: "request_too_large" }, { status: 413 });
  let body: unknown;
  try { body = JSON.parse(bodyText); } catch { return NextResponse.json({ error: "invalid_json" }, { status: 400 }); }
  if (!body || typeof body !== "object" || !("scenario" in body) || body.scenario !== "payment") {
    return NextResponse.json({ error: "invalid_scenario" }, { status: 400 });
  }

  const supabase = await createClient();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const { data: membership, error: memberError } = await supabase.from("workspace_members")
    .select("workspace_id").eq("user_id", auth.user.id).eq("role", "owner")
    .order("created_at").limit(1).maybeSingle();
  if (memberError || !membership) return NextResponse.json({ error: "workspace_not_found" }, { status: 403 });

  const { data: workspace, error: workspaceError } = await supabase.from("workspaces")
    .select("generation,mode").eq("id", membership.workspace_id).single();
  if (workspaceError || !workspace || workspace.mode !== "simulation") return NextResponse.json({ error: "workspace_not_found" }, { status: 403 });

  const { data: customer, error: customerError } = await supabase.from("customers")
    .select("external_customer_id").eq("workspace_id", membership.workspace_id)
    .order("created_at").limit(1).maybeSingle();
  if (customerError || !customer) return NextResponse.json({ error: "customer_not_found" }, { status: 400 });

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SECRET_KEY;
  if (!url || !key) return NextResponse.json({ error: "server_not_configured" }, { status: 503 });

  const admin = createAdminClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const event = {
    schema_version: 1, source: "simulation", event_type: "payment.succeeded",
    external_event_id: `demo_evt_${randomUUID()}`,
    occurred_at: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
    data: { external_payment_id: `demo_pay_${randomUUID()}`, external_customer_id: customer.external_customer_id,
      amount_minor: 25000, currency: "USD" },
  };
  const { data, error } = await admin.rpc("enqueue_event", { p_workspace_id: membership.workspace_id, p_event: event, p_expected_generation: workspace.generation });
  if (error?.message.includes("stale_generation")) return NextResponse.json({ error: "stale_generation" }, { status: 409 });
  if (error || !data?.[0] || data[0].disposition !== "queued") {
    return NextResponse.json({ error: "intake_failed" }, { status: 503 });
  }

  // The durable insert succeeded. Wake-up failure does not erase it.
  if (process.env.RF_WAKE_URL && process.env.RF_WAKE_TOKEN) {
    try {
      await fetch(process.env.RF_WAKE_URL, { method: "POST", headers: {
        "Content-Type": "application/json", "X-RevenueFlow-Token": process.env.RF_WAKE_TOKEN,
      }, body: JSON.stringify({ reason: "wake" }), signal: AbortSignal.timeout(2000) });
    } catch { /* The n8n schedule can process pending work. */ }
  }

  return NextResponse.json({ event_id: data[0].event_id, status: "queued" }, { status: 202 });
}
