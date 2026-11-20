"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

type ApiResult = { event_id?: string; status?: string; disposition?: string; error?: string };

export function DemoControls() {
  const [busy, setBusy] = useState(false);
  const [eventId, setEventId] = useState<string | null>(null);
  const [eventStatus, setEventStatus] = useState("");
  const [message, setMessage] = useState("Start a local demo to begin.");

  async function start() {
    setBusy(true);
    try {
      const client = createClient();
      const { data } = await client.auth.getUser();
      if (!data.user) {
        const { error } = await client.auth.signInAnonymously();
        if (error) throw new Error("sign-in failed");
      }
      const res = await fetch("/api/demo/start", { method: "POST" });
      if (!res.ok) throw new Error("start failed");
      setMessage("Demo workspace ready.");
    } catch { setMessage("Could not start the demo. Check the local services."); }
    finally { setBusy(false); }
  }

  async function payment() {
    setBusy(true);
    try {
      const res = await fetch("/api/demo/events", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ scenario: "payment" }) });
      const data: ApiResult = await res.json();
      if (!res.ok || !data.event_id) throw new Error("intake failed");
      setEventId(data.event_id);
      setEventStatus("queued");
      setMessage("Payment queued. Waiting for the worker.");
    } catch { setMessage("Payment request failed or its outcome is unknown. Check the activity before retrying."); }
    finally { setBusy(false); }
  }

  async function replay() {
    if (!eventId) return;
    setBusy(true);
    try {
      const res = await fetch(`/api/demo/events/${eventId}/replay`, { method: "POST" });
      const data: ApiResult = await res.json();
      if (!res.ok) throw new Error("replay failed");
      setMessage(`Replay: ${data.disposition}. The original event remains ${eventStatus}.`);
    } catch { setMessage("Replay could not be checked."); }
    finally { setBusy(false); }
  }

  useEffect(() => {
    if (!eventId || eventStatus === "processed") return;
    let active = true;
    async function poll() {
      try {
        const res = await fetch(`/api/events/${eventId}`, { cache: "no-store" });
        const data: ApiResult = await res.json();
        if (active && res.ok && data.status) setEventStatus(data.status);
      } catch { /* Retry at the next interval while mounted. */ }
    }
    void poll();
    const timer = window.setInterval(poll, 2000);
    return () => { active = false; window.clearInterval(timer); };
  }, [eventId, eventStatus]);

  return (
    <section className="mt-6 rounded border border-slate-200 bg-white p-4">
      <h2 className="font-semibold">Local demo controls</h2>
      <div className="mt-3 flex flex-wrap gap-2">
        <button className="rounded bg-blue-700 px-3 py-2 text-white disabled:opacity-50" disabled={busy} onClick={start}>Start demo</button>
        <button className="rounded border px-3 py-2 disabled:opacity-50" disabled={busy} onClick={payment}>Simulate $250 payment</button>
        <button className="rounded border px-3 py-2 disabled:opacity-50" disabled={busy || !eventId} onClick={replay}>Replay last event</button>
      </div>
      <p className="mt-3" role="status">{message} {eventStatus && `Status: ${eventStatus}`}</p>
    </section>
  );
}
