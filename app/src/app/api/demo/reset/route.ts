import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request) {
  const origin = process.env.APP_ORIGIN;
  if (!origin || request.headers.get("origin") !== origin) return NextResponse.json({ error: "invalid_origin" }, { status: 403 });
  const client = await createClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const { data: member, error: memberError } = await client.from("workspace_members").select("workspace_id")
    .eq("user_id",auth.user.id).eq("role","owner").order("created_at").limit(1).maybeSingle();
  if (memberError || !member) return NextResponse.json({ error: "workspace_not_found" }, { status: 404 });
  const { error } = await client.rpc("reset_demo", { p_workspace_id: member.workspace_id });
  if (error) return NextResponse.json({ error: "reset_failed" }, { status: 409 });
  return NextResponse.json({ status: "reset" });
}
