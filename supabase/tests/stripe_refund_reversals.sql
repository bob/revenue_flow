-- Exercise the actual queue, worker and reports, rolling back all demo data.
begin isolation level repeatable read;
create function pg_temp.process_next(expected_id text) returns void language plpgsql as $$
declare claim record;
begin
  select * into strict claim from public.claim_events(1);
  if (select external_event_id from public.event_inbox where id=claim.event_id) <> expected_id then
    raise exception 'Expected to claim %', expected_id;
  end if;
  perform public.apply_event(claim.event_id,claim.lease_token);
end $$;

do $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  suffix text := replace(gen_random_uuid()::text,'-','');
  pi text := 'pi_'||suffix;
  pay jsonb; refund jsonb; canceled jsonb; early jsonb; replacement jsonb; failed jsonb;
  period date := date_trunc('month',now() at time zone 'Europe/Lisbon')::date;
  starting_totals record; month_refunds numeric;
begin
  if exists (select 1 from public.event_inbox where status in ('pending','processing','retry_wait')) then
    raise exception 'Run this regression with a drained test inbox';
  end if;
  perform set_config('request.jwt.claim.role','service_role',true);
  select * into strict starting_totals from public.get_dashboard_totals(w);
  select coalesce(sum(refund_minor::numeric),0) into month_refunds
    from public.get_monthly_totals(w) where month_start=period;
  pay := jsonb_build_object('source','stripe_test','event_type','payment.succeeded','external_event_id','evt_P'||suffix,
    'occurred_at',now(),'data',jsonb_build_object('external_payment_id',pi,'amount_minor',25000,'currency','USD'));
  refund := pay || jsonb_build_object('event_type','refund.succeeded','stripe_event_type','refund.created',
    'external_event_id','evt_R'||suffix,'data',(pay->'data') || jsonb_build_object('external_refund_id','re_R'||suffix,'amount_minor',6000));
  canceled := refund || jsonb_build_object('external_event_id','evt_C'||suffix,'event_type','refund.canceled','stripe_event_type','refund.failed');
  early := jsonb_set(canceled,'{data,external_refund_id}',to_jsonb('re_E'||suffix)) || jsonb_build_object('external_event_id','evt_E'||suffix);
  perform public.enqueue_stripe_event(early);
  if exists (select 1 from public.claim_events(1)) then raise exception 'Claimed cancellation before payment'; end if;
  perform public.enqueue_stripe_event(pay);
  perform pg_temp.process_next(pay->>'external_event_id');
  perform pg_temp.process_next(early->>'external_event_id');
  perform public.enqueue_stripe_event(refund);
  perform pg_temp.process_next(refund->>'external_event_id');
  if (select refund_minor::numeric from public.get_dashboard_totals(w)) <> starting_totals.refund_minor::numeric+6000 then
    raise exception 'Missing initial successful refund';
  end if;

  perform public.enqueue_stripe_event(canceled);
  perform pg_temp.process_next(canceled->>'external_event_id');
  if (select disposition from public.enqueue_stripe_event(canceled)) <> 'duplicate' then raise exception 'Cancellation requeued'; end if;
  perform public.enqueue_stripe_event(refund || jsonb_build_object('external_event_id','evt_U'||suffix,'stripe_event_type','refund.updated'));
  perform pg_temp.process_next('evt_U'||suffix);
  if (select count(*) from public.get_transaction_timeline(w) where external_payment_id=pi and status='canceled') <> 2
    then raise exception 'Missing canceled refund history or stale success restored it'; end if;
  if not exists (select 1 from public.get_stripe_activity(w) where external_event_id=canceled->>'external_event_id'
                 and event_type='refund.failed' and refund_status='canceled' and status='processed')
    then raise exception 'Lost provider cancellation outcome in Activity'; end if;

  -- The full original amount is available again, even with canceled rows in history.
  replacement := jsonb_set(pay,'{data,external_refund_id}',to_jsonb('re_N'||suffix))
    || jsonb_build_object('event_type','refund.succeeded','stripe_event_type','refund.created','external_event_id','evt_N'||suffix);
  perform public.enqueue_stripe_event(replacement);
  perform pg_temp.process_next(replacement->>'external_event_id');
  if (select refund_minor::numeric from public.get_dashboard_totals(w)) <> starting_totals.refund_minor::numeric+25000 then
    raise exception 'Canceled amounts affected replacement refund';
  end if;
  failed := replacement || jsonb_build_object('event_type','refund.failed','stripe_event_type','refund.failed','external_event_id','evt_F'||suffix);
  perform public.enqueue_stripe_event(failed);
  perform pg_temp.process_next(failed->>'external_event_id');
  if not exists (select 1 from public.get_dashboard_totals(w) where refund_minor=starting_totals.refund_minor
       and gross_minor::numeric=starting_totals.gross_minor::numeric+25000 and net_minor::numeric=starting_totals.net_minor::numeric+25000)
    then raise exception 'Reversals left incorrect dashboard totals'; end if;
  if (select refund_minor::numeric from public.get_monthly_totals(w) where month_start=period) is distinct from month_refunds
    then raise exception 'Reversals left incorrect monthly totals'; end if;
  if not exists (select 1 from public.get_transaction_timeline(w) where external_payment_id=pi and status='failed')
    then raise exception 'Failed refund lost in history'; end if;
end $$;
rollback;
