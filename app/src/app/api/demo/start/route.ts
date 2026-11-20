import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request) {
  const origin = process.env.APP_ORIGIN;
  if (!origin || request.headers.get("origin") !== origin) {
    return NextResponse.json({ error: "invalid_origin" }, { status: 403 });
  }
  const supabase = await createClient();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const { data, error } = await supabase.rpc("provision_demo");
  if (error) return NextResponse.json({ error: "provisioning_failed" }, { status: 503 });
  return NextResponse.json({ workspace_id: data });
}
