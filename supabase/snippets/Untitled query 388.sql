select * from public.enqueue_event(
  'de17ddc0-83e5-41a1-adff-4c5805359fc6'::uuid,
  '{"schema_version":1,"external_event_id":"lesson06-refund-event-002","source":"simulation",
    "event_type":"refund.succeeded","occurred_at":"2026-11-17T12:10:00Z",
    "data":{"external_payment_id":"EXTERNAL_PAYMENT_ID","external_refund_id":"lesson06-refund-002",
            "amount_minor":5000,"currency":"USD"}}'::jsonb
);