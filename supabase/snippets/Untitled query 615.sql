select * from public.enqueue_event(
  'de17ddc0-83e5-41a1-adff-4c5805359fc6'::uuid,
  '{
    "schema_version": 1,
    "external_event_id": "demo_evt_n8n_001",
    "source": "simulation",
    "event_type": "payment.succeeded",
    "occurred_at": "2026-11-16T12:00:00Z",
    "data": {
      "external_payment_id": "demo_pay_n8n_001",
      "external_customer_id": "demo-customer-a",
      "amount_minor": 25000,
      "currency": "USD"
    }
  }'::jsonb
);