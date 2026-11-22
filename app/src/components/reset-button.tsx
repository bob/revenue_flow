"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
export function ResetButton() {
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState("");
  const router=useRouter();
  async function reset() {
    if (!window.confirm("Delete this local simulation's events, payments, refunds and customers?")) return;
    setBusy(true);
    try {
      const res=await fetch("/api/demo/reset",{ method:"POST" });
      if (!res.ok) throw new Error("reset failed");
      setMessage("Demo reset. Start a new payment to continue.");
      router.refresh();
    } catch { setMessage("Reset failed; inspect the local server logs."); }
    finally { setBusy(false); }
  }
  return <div className="mt-4"><button className="rounded border px-3 py-2 disabled:opacity-50" disabled={busy} onClick={reset}>Reset local demo</button><p role="status">{message}</p></div>;
}
