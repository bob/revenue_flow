"use client";

import { useState } from "react";

export function DemoNotice() {
  const [visible, setVisible] = useState(true);

  if (!visible) return null;

  return (
    <div className="mt-4 rounded border border-blue-200 bg-blue-50 p-3 text-blue-900">
      <p>These amounts are sample data.</p>
      <button className="mt-2 underline" onClick={() => setVisible(false)}>
        Dismiss notice
      </button>
    </div>
  );
}