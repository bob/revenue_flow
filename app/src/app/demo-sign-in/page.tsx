"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

export default function DemoSignInPage() {
  const [userId, setUserId] = useState<string | null>(null);
  const [message, setMessage] = useState("Checking the current session…");
  const [busy, setBusy] = useState(true);

  useEffect(() => {
    let active = true;
    async function checkSession() {
      const { data } = await createClient().auth.getUser();
      if (!active) return;
      setUserId(data.user?.id ?? null);
      setMessage(data.user ? "Signed in." : "No active session.");
      setBusy(false);
    }
    void checkSession();
    return () => { active = false; };
  }, []);

  async function signIn() {
    setBusy(true);
    const supabase = createClient();
    const { data: existing } = await supabase.auth.getUser();
    if (existing.user) {
      setUserId(existing.user.id);
      setMessage("You already have a session.");
      setBusy(false);
      return;
    }
    const { data, error } = await supabase.auth.signInAnonymously();
    setUserId(data.user?.id ?? null);
    setMessage(error ? "Sign-in failed. Check the local Auth settings." : "Signed in.");
    setBusy(false);
  }

  async function signOut() {
    setBusy(true);
    const { error } = await createClient().auth.signOut();
    if (error) {
      setMessage("Sign-out failed. Check that local Supabase is running.");
    } else {
      setUserId(null);
      setMessage("Signed out.");
    }
    setBusy(false);
  }

  return (
    <section>
      <h1 className="text-2xl font-semibold">Local demo sign-in</h1>
      <p className="mt-2" role="status">{message}</p>
      {userId && <p className="mt-2 break-all">User ID: {userId}</p>}
      <div className="mt-4 flex gap-4">
        <button className="rounded bg-blue-700 px-4 py-2 text-white disabled:opacity-50" disabled={busy} onClick={signIn}>Sign in anonymously</button>
        <button className="rounded border px-4 py-2 disabled:opacity-50" disabled={busy || !userId} onClick={signOut}>Sign out</button>
      </div>
    </section>
  );
}