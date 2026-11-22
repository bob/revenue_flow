"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export function LiveRefresh({ workspaceId }: { workspaceId: string }) {
  const router = useRouter();
  const [connected, setConnected] = useState(false);
  useEffect(() => {
    const client = createClient();
    const refresh = () => { if (document.visibilityState === "visible") router.refresh(); };
    const channel = client.channel(`revenue-${workspaceId}`)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "payments", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .on("postgres_changes", { event: "UPDATE", schema: "public", table: "payments", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "refunds", filter: `workspace_id=eq.${workspaceId}` }, refresh)
      .subscribe((status) => { setConnected(status === "SUBSCRIBED"); if (status === "SUBSCRIBED") refresh(); });
    const timer = window.setInterval(refresh, 10000);
    document.addEventListener("visibilitychange", refresh);
    return () => { window.clearInterval(timer); document.removeEventListener("visibilitychange", refresh); void client.removeChannel(channel); };
  }, [router, workspaceId]);
  return <p className="mt-2 text-sm text-slate-600">{connected ? "Live updates connected" : "Live updates disconnected; polling while visible"}</p>;
}
