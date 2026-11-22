# Stripe sandbox → n8n demo

Local-only demo. Stripe test events are verified, queued in the existing Supabase inbox, and processed by the existing RevenueFlow n8n workflow. The page uses a separate test workspace; it does not modify a visitor's simulation. It is not a public or live payment integration.

## Start

1. Start the existing local Supabase stack and Upwork n8n. Confirm the RevenueFlow processing, wake-up and recovery workflows are active.
2. Ensure `app/.env.local` contains your local Supabase settings, `RF_WAKE_URL`, `RF_WAKE_TOKEN`, and `STRIPE_SECRET_KEY` for your Stripe sandbox. Keep all values private. `stripe login list` should show the same sandbox as the key.
3. From the repository root run `bash scripts/stripe-demo.sh` and leave the terminal open. The script starts the Stripe listener and a separate local-only Next.js server at `http://127.0.0.1:3100/stripe-demo`; it gets the listener secret without printing it. Stop both with Ctrl+C.

## Show the demo

1. Open `http://127.0.0.1:3100/stripe-demo`. Click **Create $250 Stripe test payment**. The server uses Stripe's `pm_card_visa` test payment method; no card entry or real money is involved.
2. Watch the payment appear with a `payment.succeeded` event marked `processed`. In n8n (`http://localhost:5680`), open **RevenueFlow | Process events → Executions** to show the processing run. Stripe Dashboard in the selected sandbox also shows the test payment.
3. Click **Refund $50 in Stripe** for that payment. Once the succeeded refund webhook is processed, the event appears and the totals change by $250 gross, $50 refunds and $200 net relative to the starting totals. The same refund can also be issued from the Stripe sandbox Dashboard.

The page refreshes every three seconds. Stripe API success is not the same as n8n processing: wait for `processed`. If it does not appear, inspect the listener's response, Next.js output and n8n executions. The CLI, test API key and listener must use the same sandbox; if they differ, select the correct CLI sandbox with `stripe switch`. Only payments created by this demo and carrying its marker are ingested. Refunds that are not yet successful are not included. No live mode or production deployment is supported.
