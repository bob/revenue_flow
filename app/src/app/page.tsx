import { Suspense } from "react";
import { RevenueMetrics } from "@/components/revenue-metrics";

export default function Home() {
  return (
    <section>
      <h1 className="text-2xl font-semibold">Overview</h1>
      <p className="mt-2">Payments and refunds from Stripe, processed by n8n.</p>
      <Suspense fallback={<p role="status">Loading revenue…</p>}>
        <RevenueMetrics />
      </Suspense>
    </section>
  );
}
