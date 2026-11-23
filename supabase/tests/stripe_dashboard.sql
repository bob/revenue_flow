-- Run on a local test database with a drained inbox. All fixture rows roll back.
begin isolation level repeatable read;
do $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  suffix text := replace(gen_random_uuid()::text,'-','');
  pi text := 'pi_' || suffix;
  member_id uuid := gen_random_uuid();
  amount_before bigint;
  returned_before bigint;
  pay jsonb;
  refund jsonb;
  claim record;
  queued uuid;
begin
  if exists (select 1 from public.event_inbox where status in ('pending','processing','retry_wait')) then
    raise exception 'Run this regression with a drained test inbox';
  end if;
  insert into auth.users(id) values(member_id);
  insert into public.workspace_members(workspace_id,user_id) values(w,member_id);
  perform set_config('test.stripe_member',member_id::text,true);
  perform set_config('test.stripe_payment',pi,true);
  select gross_minor::bigint, refund_minor::bigint into amount_before, returned_before from public.get_dashboard_totals(w);
  pay := jsonb_build_object('source','stripe_test','event_type','payment.succeeded','external_event_id','evt_P' || suffix,
    'occurred_at',now(),'data',jsonb_build_object('currency','USD','amount_minor',1234,'external_payment_id',pi));
  refund := pay || jsonb_build_object('event_type','refund.succeeded','external_event_id','evt_R' || suffix,
    'data',(pay->'data') || jsonb_build_object('external_refund_id','re_' || suffix,'amount_minor',234));

  select event_id into strict queued from public.enqueue_stripe_event(refund) where disposition='queued';
  if exists (select 1 from public.claim_events(1)) then raise exception 'Claimed a refund before its payment'; end if;
  perform set_config('request.jwt.claim.role','service_role',true);
  if not exists (select 1 from public.get_stripe_activity(w) where event_id=queued and status='pending'
                 and event_type='refund.succeeded' and attempt_count=0) then
    raise exception 'Missing pending refund in Activity';
  end if;

  perform public.enqueue_stripe_event(pay);
  select * into strict claim from public.claim_events(1);
  perform public.apply_event(claim.event_id,claim.lease_token);
  select * into strict claim from public.claim_events(1);
  if claim.event_id <> queued then raise exception 'Expected deferred refund'; end if;
  perform public.apply_event(claim.event_id,claim.lease_token);

  -- A signed redelivery can identify an older refund without creating another event.
  refund := refund || jsonb_build_object('stripe_event_type','refund.created');
  if (select disposition from public.enqueue_stripe_event(refund)) <> 'duplicate' then raise exception 'Lost delivery deduplication'; end if;
  if (select disposition from public.enqueue_stripe_event(refund || jsonb_build_object('stripe_event_type','refund.updated'))) <> 'conflict'
    then raise exception 'One Stripe event ID cannot change type'; end if;
  -- Stripe can send refund.created and refund.updated for the same refund object.
  perform public.enqueue_stripe_event(refund || jsonb_build_object('external_event_id','evt_U' || suffix,'stripe_event_type','refund.updated'));
  select * into strict claim from public.claim_events(1);
  perform public.apply_event(claim.event_id,claim.lease_token);

  if not exists (select 1 from public.get_dashboard_totals(w) where gross_minor::bigint=amount_before+1234 and refund_minor::bigint=returned_before+234)
    then raise exception 'Wrong Overview amounts'; end if;
  if (select count(*) from public.get_transaction_timeline(w) where external_payment_id=pi) <> 2
    then raise exception 'Expected one payment and one refund in Transactions'; end if;
  if (select count(*) from public.get_stripe_activity(w) where external_payment_id=pi and status='processed') <> 3
    then raise exception 'Missing processed Stripe events in Activity'; end if;
  if (select array_agg(event_type order by external_event_id) from public.get_stripe_activity(w) where external_payment_id=pi)
     is distinct from array['payment_intent.succeeded','refund.created','refund.updated']
    then raise exception 'Activity lost original Stripe event types'; end if;
  if (select count(*) from public.delivery_actions where event_id=queued and outcome='duplicate') <> 1
    then raise exception 'Missing duplicate delivery'; end if;
  if has_function_privilege('authenticated','public.provision_demo()','EXECUTE')
    or has_function_privilege('authenticated','public.enqueue_stripe_event(jsonb)','EXECUTE')
    then raise exception 'Browser can create payment data'; end if;
end $$;

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
do $$ begin
  if exists (select 1 from public.get_stripe_activity('71de171c-62a6-4a85-99da-14d554612e17')) then
    raise exception 'A nonmember can read Stripe activity';
  end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('test.stripe_member'),true);
do $$
declare w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17'; pi text := current_setting('test.stripe_payment');
begin
  if (select count(*) from public.get_stripe_activity(w) where external_payment_id=pi) <> 3
    or (select count(*) from public.get_transaction_timeline(w) where external_payment_id=pi) <> 2 then
    raise exception 'Stripe workspace member cannot read payment and refund reports';
  end if;
end $$;
rollback;
