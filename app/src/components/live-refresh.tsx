"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export function LiveRefresh({ workspaceId, realtime }: { workspaceId: string; realtime: boolean }) {
  const router = useRouter();
  const [connected, setConnected] = useState(false);
  useEffect(() => {
    const client = realtime ? createClient() : null;
    const refresh = () => { if (document.visibilityState === "visible") router.refresh(); };
    const channel = client?.channel(`revenue-${workspaceId}`)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "payments", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .on("postgres_changes", { event: "UPDATE", schema: "public", table: "payments", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "refunds", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .on("postgres_changes", { event: "UPDATE", schema: "public", table: "refunds", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .subscribe((status) => { setConnected(status === "SUBSCRIBED"); if (status === "SUBSCRIBED") refresh(); });
    const timer = window.setInterval(refresh, realtime ? 10000 : 3000);
    document.addEventListener("visibilitychange", refresh);
    return () => { window.clearInterval(timer); document.removeEventListener("visibilitychange", refresh); if (channel && client) void client.removeChannel(channel); };
  }, [router, workspaceId, realtime]);
  return <p className="mt-2 text-sm text-slate-600">{connected ? "Live updates connected" : "Refreshing automatically"}</p>;
}
