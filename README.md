# RevenueFlow

RevenueFlow tracks USD payments and refunds from Stripe Sandbox. Follow a payment from its signed webhook to the dashboard and see how much remains after refunds.

Two refunds of USD 50 and USD 60 leave **USD 140** from a USD 250 payment. Cancel the second refund in Stripe and net collected returns to **USD 200**. Both refunds stay visible in the transaction history.

## How it works

1. **Stripe and Next.js** — A Cloudflare Tunnel exposes only the [webhook route](app/src/app/api/stripe/webhook/route.ts). Next.js verifies the signature, rejects live events and saves supported events in Supabase before notifying n8n.
2. **n8n and PostgreSQL** — *Wake-up* starts *Process events*, which claims one queued event. A [PostgreSQL function](supabase/migrations/20261123223000_refund_reversals.sql) updates the ledger and records the outcome in one transaction. *Recovery* checks for missed work and expired claims. The *Errors* workflow logs failures.
3. **Dashboard** — The [Next.js app](app/src) uses React, TypeScript, Tailwind CSS and Recharts. Supabase Auth and row-level security restrict hosted views to workspace members. The dashboard uses Supabase Realtime for those sessions and polling locally.

Duplicate deliveries appear in Activity without changing totals. Early refunds wait for their payment without consuming a retry. Only successful refunds reduce net collected.

## Dashboard

| View | What you can check |
| --- | --- |
| [Overview](app/src/components/revenue-metrics.tsx) | Gross payments, refunds, net collected, monthly trends and recent transactions |
| [Transactions](app/src/app/transactions) | Stripe IDs, refund status and filters by date, type and payment status |
| [Customers](app/src/app/customers) | Payment and refund history for the sandbox demo customer |
| [Activity](app/src/app/activity) | Stripe events, delivery outcomes, processing attempts and the last recovery check |

## Run locally

Follow the [sandbox walkthrough](docs/stripe-demo.md) using the [environment template](app/.env.example) and [Supabase migrations](supabase/migrations). Configure the [four n8n workflows](docs/stripe-demo.md#n8n-workflows) separately. Their exports are not included.

See the [SQL regression tests](supabase/tests) and [sandbox verification notes](docs/evidence.md) for duplicate deliveries and out-of-order refunds.
