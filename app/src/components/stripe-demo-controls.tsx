"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";

export function StripeDemoControls({ payments }: { payments: { id: string; amount: number; refunded: number }[] }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  useEffect(() => {
    const timer = window.setInterval(() => router.refresh(), 3000);
    return () => window.clearInterval(timer);
  }, [router]);

  async function run(kind: "payment" | "refund", paymentId?: string) {
    setBusy(true);
    setMessage(kind === "payment" ? "Creating Stripe test payment…" : "Creating Stripe test refund…");
    try {
      const response = await fetch(`/api/stripe/demo/${kind}`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify(paymentId ? { paymentId } : {}),
      });
      if (!response.ok) throw new Error("request_failed");
      const result = await response.json();
      setMessage(`Stripe status: ${result.status}. Waiting for the webhook and n8n; the page refreshes automatically.`);
      router.refresh();
    } catch { setMessage("Stripe request failed. Check the test key, listener and server logs."); }
    finally { setBusy(false); }
  }

  return <div className="mt-5 space-y-4">
    <button className="rounded bg-blue-700 px-4 py-2 text-white disabled:opacity-50" disabled={busy} onClick={() => run("payment")}>Create $250 Stripe test payment</button>
    <p role="status">{message}</p>
    {payments.map(payment => <div key={payment.id} className="flex flex-wrap items-center gap-3 rounded border bg-white p-3">
      <code className="break-all text-sm">{payment.id}</code>
      <span>${(payment.amount / 100).toFixed(2)} · refunded ${(payment.refunded / 100).toFixed(2)}</span>
      <button className="rounded border border-blue-700 px-3 py-1 text-blue-700 disabled:opacity-40" disabled={busy || payment.amount - payment.refunded < 5000} onClick={() => run("refund", payment.id)}>Refund $50 in Stripe</button>
    </div>)}
  </div>;
}
