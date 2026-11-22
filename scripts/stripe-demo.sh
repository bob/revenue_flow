#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
if command -v stripe >/dev/null 2>&1; then
  stripe_cli="$(command -v stripe)"
elif [[ -x "$HOME/.stripe/bin/stripe" ]]; then
  stripe_cli="$HOME/.stripe/bin/stripe"
else
  printf '%s\n' 'Stripe CLI not found. Install it and run stripe login first.' >&2
  exit 1
fi

export STRIPE_DEMO_ENABLED=true
export APP_ORIGIN=http://127.0.0.1:3100
# Capture the CLI listener secret without printing or storing it in the repo.
export STRIPE_WEBHOOK_SECRET="$("$stripe_cli" listen --print-secret)"
if [[ "$STRIPE_WEBHOOK_SECRET" != whsec_* ]]; then
  printf '%s\n' 'Could not obtain the Stripe CLI signing secret.' >&2
  exit 1
fi

"$stripe_cli" listen --events payment_intent.succeeded,refund.created,refund.updated --forward-to 127.0.0.1:3100/api/stripe/webhook \
  > >(sed -E 's/whsec_[^[:space:]]+/[redacted]/g') 2>&1 &
listener_pid=$!
trap 'kill "$listener_pid" 2>/dev/null || true' EXIT
trap 'exit 130' INT TERM
printf '%s\n' 'Starting Stripe sandbox demo at http://127.0.0.1:3100/stripe-demo'
cd "$project_dir/app"
npm run dev -- --hostname 127.0.0.1 --port 3100
