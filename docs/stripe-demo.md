# Stripe sandbox webhook → RevenueFlow → n8n

Stripe sends events to the existing RevenueFlow app on port 3000 through an HTTPS tunnel. RevenueFlow verifies the webhook, queues the event in local Supabase, and the existing n8n worker processes it. Payments and refunds are created in Stripe Dashboard. Stripe CLI and its listener are not used.

## Set up once

1. Start local Supabase and the existing Upwork n8n. The RevenueFlow worker, wake-up and recovery workflows should be active.
2. Configure your tunnel to forward **only** the path `/api/stripe/webhook` to `http://127.0.0.1:3000` without rewriting the path. Block other paths at the tunnel, including `/` and `/_next/`; do not expose the local app or n8n editor. Note the HTTPS hostname provided by the tunnel.
3. In the **same Stripe sandbox**, open Workbench → Webhooks → **Create an event destination**. Choose **Your account**, the **Snapshot** event format and a webhook endpoint. Select `payment_intent.succeeded`, `refund.created`, and `refund.updated`. Set its URL to `https://<your-tunnel-host>/api/stripe/webhook`. See [Stripe's webhook setup](https://docs.stripe.com/webhooks).
4. Open the created destination and reveal its signing secret. In ignored `app/.env.local`, set `STRIPE_WEBHOOK_SECRET` to that secret and set `STRIPE_DEMO_ENABLED=true`. Keep the existing sandbox `STRIPE_SECRET_KEY` and local database/n8n settings. The Dashboard endpoint's secret is **different** from any old Stripe CLI listener secret; replace the old value. Do not paste the secret into chat or Git.

For a Cloudflare named tunnel with a domain already on Cloudflare: in **Networking → Tunnels → your tunnel → Routes → Add route → Published application**, select a hostname, set the route path to `/api/stripe/webhook` and set the service URL to `http://127.0.0.1:3000`. Do not add a broader catch-all route to the app on that hostname. Start the tunnel connector using Cloudflare's instructions. A named public hostname requires a domain on Cloudflare; a Quick Tunnel that forwards the whole port does not provide this path restriction. Check both the public root and webhook path as described below. [Cloudflare setup](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/get-started/create-remote-tunnel/)

## Run and demonstrate

1. In `~/Projects/revenue_flow/app`, run `npm run dev -- --hostname 127.0.0.1 --port 3000`. Restart the server after changing `.env.local`. Keep the tunnel running while demonstrating.
2. Open `http://127.0.0.1:3000/stripe-demo` locally. From outside the tunnel, the public root URL should return 404. A `POST` to the public `/api/stripe/webhook` without a Stripe signature should return 400 with `missing_signature`.
3. In Stripe Dashboard, select the same sandbox. Under **Payments**, use **Create payment** if available; choose USD and enter Stripe's [test card](https://docs.stripe.com/testing) `4242 4242 4242 4242`, a future expiry and any three-digit CVC. Use fictional details. Dashboard payment controls depend on account capabilities.
4. Wait for `payment.succeeded` to show **processed** on the RevenueFlow page. Open **RevenueFlow | Process events → Executions** in n8n at `http://localhost:5680` to show the workflow run.
5. In Stripe Dashboard, open the test payment and select **Refund**. After the refund succeeds, wait for `refund.succeeded` and inspect the totals. The application has no payment or refund buttons.

The integration processes successful USD PaymentIntents and successful refunds for them. It saves no customer names or card details. Other currencies and event types are ignored, and refund status corrections after success are not reconciled. The webhook acknowledges only after durable enqueue; a 2xx does not itself mean n8n finished processing. This is a local test demo, not a production payments integration.

If a Stripe payment is not visible, inspect the destination's event delivery status in Stripe Workbench, check that the tunnel preserves the webhook path, and compare its signing secret with the private environment setting. Then inspect the RevenueFlow inbox and n8n execution. Dashboard-originated end-to-end delivery over a real tunnel requires the user's tunnel URL and Dashboard signing secret; it has not yet been verified by the local signature tests.
