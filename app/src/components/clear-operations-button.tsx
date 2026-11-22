"use client";

import { useState, useTransition } from "react";
import { clearOperations } from "@/app/actions";

export function ClearOperationsButton({ generation }: { generation: number }) {
  const [pending, startTransition] = useTransition();
  const [message, setMessage] = useState("");

  function confirmReset() {
    if (!window.confirm("Clear all payments, refunds and activity from this RevenueFlow demo? Stripe keeps its sandbox records.")) return;
    setMessage("");
    startTransition(async () => {
      try {
        setMessage(await clearOperations(generation));
      } catch {
        setMessage("Could not confirm the reset. Refresh the dashboard before trying again.");
      }
    });
  }

  return <div className="mt-8 border-t border-slate-200 pt-4">
    <button type="button" onClick={confirmReset} disabled={pending}
      className="rounded border border-red-300 bg-white px-4 py-2 text-red-800 hover:bg-red-50 disabled:opacity-50">
      {pending ? "Clearing…" : "Clear demo operations"}
    </button>
    <p aria-live="polite" className="mt-2 text-sm">{message}</p>
  </div>;
}
