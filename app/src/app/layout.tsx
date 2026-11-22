import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";
import Link from "next/link";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});

export const metadata: Metadata = {
  title: "RevenueFlow",
  description: "Fictional revenue dashboard demo",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html
      lang="en"
      className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}
    >
      <body className="min-h-full flex flex-col">
        <header className="border-b border-slate-200 bg-white">
          <div className="mx-auto max-w-5xl px-4 py-5">
            <p className="text-xl font-bold text-slate-900">RevenueFlow</p>
            <p className="mt-1 text-sm text-slate-600">Fictional data / Demo USD</p>
            <nav aria-label="Main navigation" className="mt-4 flex flex-wrap gap-4">
              <Link className="text-blue-700 underline focus-visible:outline-2" href="/">Overview</Link>
              <Link className="text-blue-700 underline focus-visible:outline-2" href="/customers">Customers</Link>
              <Link className="text-blue-700 underline focus-visible:outline-2" href="/transactions">Transactions</Link>
              <Link className="text-blue-700 underline focus-visible:outline-2" href="/activity">Activity</Link>
              {process.env.NODE_ENV === "development" && process.env.STRIPE_DEMO_ENABLED === "true" && <Link className="text-blue-700 underline focus-visible:outline-2" href="/stripe-demo">Stripe test demo</Link>}
            </nav>
          </div>
        </header>
        <main className="mx-auto w-full max-w-5xl flex-1 px-4 py-8 text-slate-900">
          {children}
        </main>
      </body>
    </html>
  );
}
