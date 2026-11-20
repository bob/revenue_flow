import { DemoNotice } from "@/components/demo-notice";
import { formatUsd } from "@/lib/money";
import { DemoControls } from "@/components/demo-controls";

export default function Home() {
  return (
    <section>
      <DemoNotice />

      <h1>Overview</h1>
      <p>Welcome to the RevenueFlow demo.</p>
      <p>All values shown in this lesson are fictional.</p>

      <div className="mt-6 grid gap-4 sm:grid-cols-3">
        <article className="rounded-lg border border-slate-200 bg-white p-4">
          <h2 className="text-sm font-medium text-slate-600">Gross collected</h2>
          <p className="mt-2 text-2xl font-semibold">{formatUsd(30000)}</p>
        </article>
        <article className="rounded-lg border border-slate-200 bg-white p-4">
          <h2 className="text-sm font-medium text-slate-600">Refunds</h2>
          <p className="mt-2 text-2xl font-semibold">{formatUsd(2000)}</p>
        </article>
        <article className="rounded-lg border border-slate-200 bg-white p-4">
          <h2 className="text-sm font-medium text-slate-600">Net collected</h2>
          <p className="mt-2 text-2xl font-semibold">{formatUsd(28000)}</p>
        </article>
      </div>

      <DemoControls />
    </section>
  );
}