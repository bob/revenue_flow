-- Queue one fixed-size refund for a local simulation workspace. The caller must
-- first verify the signed-in owner; this function is restricted to service_role.
create function public.queue_demo_refund(p_workspace_id uuid, p_expected_generation bigint)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path = '' as $$
declare
  v_generation bigint;
  v_external_payment_id text;
  v_event jsonb;
begin
  if p_expected_generation is null then raise exception 'expected_generation_required'; end if;
  -- Serialize selection with other demo refunds, resets and event application.
  select w.generation into v_generation from public.workspaces w
    where w.id = p_workspace_id and w.mode = 'simulation' for update;
  if not found then raise exception 'workspace_not_found'; end if;
  if v_generation <> p_expected_generation then raise exception 'stale_generation'; end if;

  -- Count already queued refunds as reserved to avoid two rapid clicks choosing
  -- the same remaining balance. Failed/dead events no longer reserve funds.
  select p.external_payment_id into v_external_payment_id
  from public.payments p
  where p.workspace_id = p_workspace_id and p.source = 'simulation' and p.status = 'succeeded'
    and p.amount_minor
      - coalesce((select sum(r.amount_minor) from public.refunds r
                  where r.workspace_id = p.workspace_id and r.payment_id = p.id), 0)
      - coalesce((select sum((e.payload->'data'->>'amount_minor')::numeric) from public.event_inbox e
                  where e.workspace_id = p.workspace_id and e.generation = v_generation
                    and e.event_type = 'refund.succeeded' and e.status in ('pending','processing','retry_wait')
                    and e.payload->'data'->>'external_payment_id' = p.external_payment_id), 0) >= 5000
  order by p.occurred_at desc, p.id desc limit 1;
  if not found then return; end if;

  v_event := jsonb_build_object(
    'schema_version', 1, 'source', 'simulation', 'event_type', 'refund.succeeded',
    'external_event_id', 'demo_refund_event_' || gen_random_uuid()::text,
    'occurred_at', to_char(clock_timestamp() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'data', jsonb_build_object('external_payment_id', v_external_payment_id,
      'external_refund_id', 'demo_refund_' || gen_random_uuid()::text,
      'amount_minor', 5000, 'currency', 'USD')
  );
  return query select e.event_id, e.disposition
    from public.enqueue_event(p_workspace_id, v_event, v_generation) e;
end $$;
revoke all on function public.queue_demo_refund(uuid,bigint) from public, anon, authenticated;
grant execute on function public.queue_demo_refund(uuid,bigint) to service_role;
