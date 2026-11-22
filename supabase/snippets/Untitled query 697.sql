select public.record_failure(
  'EVENT_UUID'::uuid, 'LEASE_TOKEN_UUID'::uuid, 'SIMULATED_TEMPORARY', 'transient'
);