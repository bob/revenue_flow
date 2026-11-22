import "server-only";
import { headers } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { formatUsd } from "@/lib/money";

const workspaceId = "71de171c-62a6-4a85-99da-14d554612e17";
const loopbackHost = /^(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?$/i;

export async function dashboardContext() {
  // The private development console runs on loopback, with a local Supabase.
  // The public tunnel forwards only the signed webhook.
  const host = (await headers()).get("host") ?? "";
  const databaseUrl = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL!);
  // Next sets its private origin from the actual server listener. Require an
  // explicit IPv4 loopback bind as well as a local Host and local database.
  const loopbackListener = /^http:\/\/127\.0\.0\.1:[0-9]+$/.test(process.env.__NEXT_PRIVATE_ORIGIN ?? "");
  if (process.env.NODE_ENV === "development" && loopbackListener && loopbackHost.test(host) && loopbackHost.test(databaseUrl.host)) {
    return { state: "ready" as const, db: createAdminClient(), workspaceId, realtime: false, canClear: true };
  }

  const db = await createClient();
  const { data: auth } = await db.auth.getUser();
  if (!auth.user) return { state: "forbidden" as const };
  const { data: membership, error } = await db.from("workspace_members")
    .select("role").eq("workspace_id", workspaceId).eq("user_id", auth.user.id).maybeSingle();
  if (error) return { state: "error" as const };
  if (!membership) return { state: "forbidden" as const };
  return { state: "ready" as const, db, workspaceId, realtime: true, canClear: membership.role === "owner" };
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

export type TimelineRow = { row_type: "payment" | "refund"; row_id: string; external_id: string; external_payment_id: string; occurred_at: string; amount_minor: string; status: string };
