"use server";

import { revalidatePath } from "next/cache";
import { headers } from "next/headers";
import { dashboardContext } from "@/lib/dashboard";

export async function clearOperations(generation: number) {
  // Next checks the Origin against the request host for Server Actions.
  // This destructive browser action also requires an Origin to be present.
  const origin = (await headers()).get("origin");
  if (!origin || origin === "null" || !Number.isSafeInteger(generation) || generation < 1) {
    return "Invalid reset request.";
  }

  const context = await dashboardContext();
  if (context.state !== "ready" || !context.canClear) return "Owner access is required to clear operations.";
  const { data: cleared, error } = await context.db.rpc("clear_stripe_operations", {
    p_expected_generation: generation,
  });
  if (error) return "Could not clear operations. Please try again.";

  revalidatePath("/", "layout");
  return cleared ? "Demo operations cleared." : "The demo has already been reset. Refreshed the dashboard.";
}
