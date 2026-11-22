-- Local regression; all financial, queue and membership changes roll back.
begin isolation level repeatable read;
do $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  other_workspace uuid;
  other_customer uuid;
  viewer uuid := gen_random_uuid();
  suffix text := replace(gen_random_uuid()::text,'-','');
  pay jsonb;
  refund jsonb;
  pending jsonb;
  next_pay jsonb;
  g bigint;
  claim record;
begin
  if exists (select 1 from public.event_inbox where status in ('pending','processing','retry_wait')) then
    raise exception 'Run with a drained test inbox';
  end if;
  select generation into strict g from public.workspaces where id=w;
  insert into public.workspaces(name) values('Other workspace') returning id into other_workspace;
  insert into public.customers(workspace_id,external_customer_id,name)
    values(other_workspace,'other','Other') returning id into other_customer;
  insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    values(other_workspace,other_customer,'simulation','other',999,'USD','succeeded',now());

  insert into auth.users(id) values(viewer);
  insert into public.workspace_members(workspace_id,user_id,role) values(w,viewer,'member');
  perform set_config('request.jwt.claim.sub',viewer::text,true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  begin
    perform public.clear_stripe_operations(g);
    raise exception 'Read-only member cleared Stripe operations';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon','public.clear_stripe_operations(bigint)','execute') then
    raise exception 'Anonymous role has reset privileges';
  end if;

  pay := jsonb_build_object('source','stripe_test','event_type','payment.succeeded','external_event_id','evt_P'||suffix,
    'occurred_at',now(),'data',jsonb_build_object('external_payment_id','pi_P'||suffix,'amount_minor',2500,'currency','USD'));
  refund := pay || jsonb_build_object('external_event_id','evt_R'||suffix,'event_type','refund.succeeded',
    'data',(pay->'data') || jsonb_build_object('external_refund_id','re_R'||suffix,'amount_minor',500));
  pending := jsonb_set(pay,'{data,external_payment_id}',to_jsonb('pi_Q'||suffix))
    || jsonb_build_object('external_event_id','evt_Q'||suffix);
  perform public.enqueue_stripe_event(pay);
  select * into strict claim from public.claim_events(1);
  perform public.apply_event(claim.event_id,claim.lease_token);
  perform public.enqueue_stripe_event(refund);
  select * into strict claim from public.claim_events(1);
  perform public.apply_event(claim.event_id,claim.lease_token);
  perform public.enqueue_stripe_event(pending);
  select * into strict claim from public.claim_events(1);

  update public.workspace_members set role='owner' where workspace_id=w and user_id=viewer;
  if public.clear_stripe_operations(g) is not true then raise exception 'Owner reset failed'; end if;
  if exists(select 1 from public.payments where workspace_id=w)
    or exists(select 1 from public.refunds where workspace_id=w)
    or exists(select 1 from public.event_inbox where workspace_id=w)
    or exists(select 1 from public.delivery_actions where workspace_id=w)
    or exists(select 1 from public.processing_attempts where workspace_id=w) then
    raise exception 'Reset left operations in the workspace';
  end if;
  if not exists(select 1 from public.payments where workspace_id=other_workspace) then
    raise exception 'Reset affected another workspace';
  end if;
  if (select disposition from public.enqueue_stripe_event(pay)) <> 'cleared'
    or (select disposition from public.enqueue_stripe_event(refund || jsonb_build_object('external_event_id','evt_L'||suffix))) <> 'cleared'
    or (select disposition from public.enqueue_stripe_event(pending)) <> 'cleared'
    or exists(select 1 from public.event_inbox where workspace_id=w) then
    raise exception 'Late Stripe delivery recreated cleared activity';
  end if;

  next_pay := jsonb_set(pay,'{data,external_payment_id}',to_jsonb('pi_N'||suffix))
    || jsonb_build_object('external_event_id','evt_N'||suffix);
  perform public.enqueue_stripe_event(next_pay);
  select * into strict claim from public.claim_events(1);
  perform public.apply_event(claim.event_id,claim.lease_token);
  if public.clear_stripe_operations(g) or (select gross_minor from public.get_dashboard_totals(w)) <> '2500' then
    raise exception 'A repeated reset deleted the new demo payment';
  end if;
end $$;
rollback;
