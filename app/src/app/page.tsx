import { DemoNotice } from "@/components/demo-notice";
import { DemoControls } from "@/components/demo-controls";
import { ResetButton } from "@/components/reset-button";
import { Suspense } from "react";
import { RevenueMetrics } from "@/components/revenue-metrics";

export default function Home() {
  return (
    <section>
      <DemoNotice />

      <h1>Overview</h1>
      <p>Welcome to the RevenueFlow demo.</p>
      <p>All values shown in this lesson are fictional.</p>

      <Suspense fallback={<p role="status">Loading revenue…</p>}>
        <RevenueMetrics />
      </Suspense>

      <DemoControls />
      <ResetButton />
    </section>
  );
}