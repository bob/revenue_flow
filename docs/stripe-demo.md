# Stripe Dashboard sandbox → n8n

Payments and refunds are created in the Stripe Dashboard sandbox. The existing RevenueFlow application on port 3000 receives verified events, queues them in local Supabase, and the existing n8n worker processes them. The Stripe page in RevenueFlow displays results; it cannot create payments or refunds.

## Start

1. Start local Supabase and the existing Upwork n8n. The RevenueFlow worker, wake-up and recovery workflows should be active.
2. In the Stripe CLI, the active account must be the same sandbox used in Stripe Dashboard. Keep the test key in the ignored `app/.env.local`.
3. Run `cd ~/Projects/revenue_flow && bash scripts/stripe-demo.sh` and leave the terminal open. The script starts the existing application on port 3000 if needed and forwards Stripe events to it. The Stripe CLI is used **only as a listener**, not to create payments or refunds. The script stores the current listener signing secret and the local demo flag in `.env.local`.
4. Open `http://127.0.0.1:3000/stripe-demo`. Stop the listener with Ctrl+C. If the application was already running, the script leaves it running.

## Demonstrate

1. In Stripe Dashboard, select the **same sandbox** as the listener. Under **Payments**, use **Create payment** if it is available for the sandbox. Choose USD and a test amount, and enter Stripe's [test card](https://docs.stripe.com/testing) `4242 4242 4242 4242`, a future expiry and any three-digit CVC. Use fictional details. Availability and labels depend on the account; Dashboard payment creation was not visually verified by this project.
2. In RevenueFlow's Stripe page, wait for `payment.succeeded` to show **processed**. Open **RevenueFlow | Process events → Executions** in n8n at `http://localhost:5680` to show the workflow run.
3. In Stripe Dashboard's sandbox **Payments**, open the test payment and select **Refund**. Enter a full or partial amount and confirm. After the refund succeeds, wait for `refund.succeeded` on the RevenueFlow page and inspect the updated totals.

The existing integration processes successful USD PaymentIntents and successful refunds for them arriving while the listener is running. It uses a separate local test workspace and saves no customer names or card details. Events in other currencies and other event types are ignored; refund status corrections after success are not reconciled. The page automatically refreshes. It is a local test demo, not a production payment integration.

If the Stripe Dashboard cannot create a payment directly, check the account's available payment options; a sandbox Payment Link created in Stripe Dashboard is an alternative Stripe-hosted flow. A successful webhook response means accepted for processing; inspect n8n if an event does not reach `processed`.
