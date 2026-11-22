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

# The CLI only forwards events. Payments and refunds are made in Stripe Dashboard.
export STRIPE_WEBHOOK_SECRET="$("$stripe_cli" listen --print-secret)"
if [[ "$STRIPE_WEBHOOK_SECRET" != whsec_* ]]; then
  printf '%s\n' 'Could not obtain the Stripe listener signing secret.' >&2
  exit 1
fi
export REVENUEFLOW_DEMO_ENV="$project_dir/app/.env.local"
python3 - <<'PY'
import os
from pathlib import Path
p = Path(os.environ['REVENUEFLOW_DEMO_ENV'])
if not p.exists():
    raise SystemExit('app/.env.local is missing; configure the local app first.')
updates = {'STRIPE_DEMO_ENABLED': 'true', 'STRIPE_WEBHOOK_SECRET': os.environ['STRIPE_WEBHOOK_SECRET']}
lines = p.read_text().splitlines()
for key, value in updates.items():
    lines = [line for line in lines if not line.startswith(key + '=')]
    lines.append(key + '=' + value)
p.write_text('\n'.join(lines) + '\n')
PY

app_pid=""
cleanup() { if [[ -n "$app_pid" ]]; then kill "$app_pid" 2>/dev/null || true; fi; }
trap cleanup EXIT
trap 'exit 130' INT TERM
if curl -fsS http://127.0.0.1:3000/api/health >/dev/null 2>&1; then
  printf '%s\n' 'Using the existing RevenueFlow server on port 3000.'
else
  printf '%s\n' 'Starting the existing RevenueFlow project on port 3000.'
  (cd "$project_dir/app" && npm run dev -- --hostname 127.0.0.1 --port 3000) &
  app_pid=$!
fi
printf '%s\n' 'Demo page: http://127.0.0.1:3000/stripe-demo'
printf '%s\n' 'Create payments and refunds in Stripe Dashboard sandbox. Press Ctrl+C to stop the listener.'
"$stripe_cli" listen --events-from @self --events payment_intent.succeeded,refund.created,refund.updated --forward-to 127.0.0.1:3000/api/stripe/webhook \
  2>&1 | sed -E 's/whsec_[^[:space:]]+/[redacted]/g'
