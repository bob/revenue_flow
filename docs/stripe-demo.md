# RevenueFlow with Stripe sandbox

Create payments and refunds in the Stripe Dashboard. RevenueFlow verifies Stripe's signature, commits the event to the Supabase inbox and wakes **RevenueFlow | Process events** via **RevenueFlow | Wake-up**. The worker records the transaction and its processing attempt atomically. **RevenueFlow | Recovery** checks the queue every minute, including when a wake-up is missed.

## Local setup

1. Start the RevenueFlow Supabase project and apply its migrations with `npx supabase migration up --local` from the repository root. Start the shared Upwork n8n instance on port 5680 with the RevenueFlow workflows active.
2. Set `NEXT_PUBLIC_SUPABASE_URL` to the local API, `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` to its publishable key and `SUPABASE_SECRET_KEY` to its server key in `app/.env.local`. Set `RF_WAKE_URL` to the existing production webhook URL for **RevenueFlow | Wake-up** and `RF_WAKE_TOKEN` to its header credential.
3. Configure the HTTPS tunnel to forward only `/api/stripe/webhook` to `http://127.0.0.1:3000`, preserving the path. The dashboard is a private local console. The public root should return 404. For a Cloudflare named tunnel, configure the path on the published application route. [Cloudflare tunnel setup](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/get-started/create-remote-tunnel/)
4. In the Stripe sandbox, configure a snapshot event destination for **Your account**. Select `payment_intent.succeeded`, `refund.created`, `refund.updated` and `refund.failed` (also used for cancellations). Enter the tunnel's HTTPS webhook URL. Save its signing secret as `STRIPE_WEBHOOK_SECRET` in `app/.env.local`. Only the endpoint signing secret is needed for the application to receive Stripe events. [Stripe webhook setup](https://docs.stripe.com/webhooks)
5. From `app/`, run `npm run dev`. This binds the dashboard to IPv4 loopback. Open [Overview](http://127.0.0.1:3000/). A hosted instance requires an authenticated Supabase user with membership in the Stripe workspace.

## Demonstrate a payment and refund

Create a successful USD payment in the Stripe sandbox and open its PaymentIntent. Overview shows gross, refunds, net and recent transactions. Transactions shows the amount and PaymentIntent ID. Activity shows the event, delivery outcome and worker attempts for that payment.

Issue a partial or full refund in Stripe. A succeeded refund creates a separate transaction with its refund ID and original PaymentIntent ID. Gross stays the same and net falls by the refunded amount. A refund received before its payment remains pending until the payment is processed. Redelivering an event records a duplicate delivery. Activity shows the original Stripe event names, so `refund.created` and `refund.updated` can appear separately for one refund in the ledger. Older refund events show `refund.succeeded` until their original type is recovered from Stripe.

To start a fresh demonstration, choose **Clear demo operations** at the bottom of Overview and confirm. This clears the RevenueFlow ledger, queue, deliveries and attempts for the Stripe workspace. The next sandbox payment starts the new ledger. Stripe keeps its own records, and later deliveries for cleared PaymentIntents are ignored. The control is available in the private local console and to the signed-in workspace owner.

To trace a missing update, inspect the event delivery in Stripe Workbench, then Activity and the **RevenueFlow | Process events** executions in n8n. The local console refreshes visible pages every three seconds. A later check by Recovery can take up to the next scheduled run for a single pending event.

Cancel an eligible sandbox refund in Stripe. Activity can show `refund.failed` with refund status `canceled`. Transactions keeps the original amount and marks the refund canceled. Only succeeded refunds contribute to Overview and monthly totals. To recover a missed cancellation after enabling the subscription, resend its original event from Stripe Workbench.
