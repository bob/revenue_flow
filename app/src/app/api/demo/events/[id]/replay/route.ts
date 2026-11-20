import { createClient as createAdminClient } from "@supabase/supabase-js";
import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const origin = process.env.APP_ORIGIN;
  if (!origin || request.headers.get("origin") !== origin) return NextResponse.json({ error: "invalid_origin" }, { status: 403 });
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
  const { data: event, error } = await admin.from("event_inbox").select("workspace_id,payload,status,generation").eq("id",id).maybeSingle();
  if (error) return NextResponse.json({ error: "replay_unavailable" }, { status: 503 });
  if (!event) return NextResponse.json({ error: "not_found" }, { status: 404 });
  const { data: member, error: memberError } = await supabase.from("workspace_members").select("workspace_id")
    .eq("workspace_id",event.workspace_id).eq("user_id",auth.user.id).maybeSingle();
  if (memberError || !member) return NextResponse.json({ error: "not_found" }, { status: 404 });
  // Lesson 06 must make generation checks atomic with enqueue before enabling reset.
  const { data: workspace, error: workspaceError } = await admin.from("workspaces").select("generation").eq("id",event.workspace_id).single();
  if (workspaceError || !workspace || workspace.generation !== event.generation) return NextResponse.json({ error: "stale_event" }, { status: 409 });
  const { data, error: enqueueError } = await admin.rpc("enqueue_event", { p_workspace_id: event.workspace_id, p_event: event.payload });
  if (enqueueError || !data?.[0]) return NextResponse.json({ error: "replay_unavailable" }, { status: 503 });
  return NextResponse.json({ event_id: id, disposition: data[0].disposition, original_status: event.status },
    { status: data[0].disposition === "conflict" ? 409 : 200 });
}
