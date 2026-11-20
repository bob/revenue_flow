import { createClient as createAdminClient } from "@supabase/supabase-js";
import { connection, NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function GET(_request: Request, context: { params: Promise<{ id: string }> }) {
  await connection();
  const { id } = await context.params;
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) {
    return NextResponse.json({ error: "not_found" }, { status: 404 });
  }
  const supabase = await createClient();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SECRET_KEY;
  if (!url || !key) return NextResponse.json({ error: "server_not_configured" }, { status: 503 });

  const admin = createAdminClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: event, error } = await admin.from("event_inbox")
    .select("id, workspace_id, status, attempt_count, processed_at").eq("id", id).maybeSingle();

  if (error) return NextResponse.json({ error: "status_unavailable" }, { status: 503 });
  if (!event) return NextResponse.json({ error: "not_found" }, { status: 404 });

  const { data: membership, error: memberError } = await supabase.from("workspace_members")
    .select("workspace_id").eq("workspace_id", event.workspace_id).eq("user_id", auth.user.id).maybeSingle();

  if (memberError || !membership) return NextResponse.json({ error: "not_found" }, { status: 404 });

  return NextResponse.json({ event_id: event.id, status: event.status, attempt_count: event.attempt_count, processed_at: event.processed_at },
    { headers: { "Cache-Control": "no-store" } });
}
