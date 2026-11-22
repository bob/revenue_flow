import { createClient } from "@supabase/supabase-js";
import Stripe from "stripe";

export const STRIPE_DEMO_WORKSPACE = "71de171c-62a6-4a85-99da-14d554612e17";

// This is a local portfolio demo, not an internet-facing payments integration.
export function localDemoEnabled() {
  return process.env.NODE_ENV === "development" && process.env.STRIPE_DEMO_ENABLED === "true";
}

export function stripeDemoClient() {
  const key = process.env.STRIPE_SECRET_KEY;
  if (!key || !/^(sk|rk)_test_/.test(key)) throw new Error("stripe_test_key_required");
  return new Stripe(key);
}

export function demoDatabase() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SECRET_KEY;
  if (!url || !key) throw new Error("database_not_configured");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

export function validDemoRequest(request: Request) {
  const origin = process.env.APP_ORIGIN;
  if (!localDemoEnabled() || !origin || request.headers.get("origin") !== origin) return false;
  try {
    const allowed = new URL(origin);
    return ["localhost", "127.0.0.1", "[::1]"].includes(allowed.hostname) &&
      request.headers.get("host") === allowed.host;
  } catch { return false; }
}
