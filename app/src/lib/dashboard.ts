import { createClient } from "@/lib/supabase/server";
import { formatUsd } from "@/lib/money";

export async function dashboardContext() {
  const db = await createClient();
  const { data: auth, error } = await db.auth.getUser();
  if (error || !auth.user) return { db, state: "signed-out" as const };
  const { data: member, error: memberError } = await db.from("workspace_members")
    .select("workspace_id").eq("user_id", auth.user.id)
    .order("created_at").order("workspace_id").limit(1).maybeSingle();
  if (memberError) return { db, state: "error" as const };
  if (!member) return { db, state: "no-workspace" as const };
  return { db, state: "ready" as const, workspaceId: member.workspace_id as string };
}

export function displayAmount(cents: string) {
  if (!/^-?\d+$/.test(cents)) throw new Error("Invalid amount");
  const n = BigInt(cents);
  const limit = BigInt("1000000000000");
  if (n > limit || n < -limit) throw new RangeError("Amount outside supported range");
  return formatUsd(Number(n));
}

export function lisbonTime(value: string) {
  return new Intl.DateTimeFormat("en-GB", { dateStyle: "medium", timeStyle: "short", timeZone: "Europe/Lisbon" }).format(new Date(value));
}

export type TimelineRow = { row_type: "payment" | "refund"; row_id: string; occurred_at: string; amount_minor: string; status: string };
