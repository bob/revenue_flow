-- Run against local Supabase after dashboard_completion; all fixtures roll back.
begin;
do $$
declare
  u uuid := gen_random_uuid(); outsider uuid := gen_random_uuid(); w uuid; w2 uuid;
  payload jsonb := '{"schema_version":1,"external_event_id":"test-dashboard-event","source":"simulation","event_type":"payment.succeeded","occurred_at":"2026-11-16T12:00:00Z","data":{"external_payment_id":"test-dashboard-payment","external_customer_id":"demo_customer_01","amount_minor":25000,"currency":"USD"}}';
  result record;
begin
  insert into auth.users(id) values (u),(outsider);
  perform set_config('request.jwt.claim.sub',u::text,true);
  w := public.provision_demo();
  if public.provision_demo() <> w then raise exception 'provision must reuse workspace'; end if;
  if (select count(*) from public.customers where workspace_id=w) <> 3 then raise exception 'expected three seeded customers'; end if;
  if (select count(*) from public.payments where workspace_id=w) <> 3 then raise exception 'expected three seeded payments'; end if;
  if (select count(*) from public.refunds where workspace_id=w) <> 2 then raise exception 'expected two seeded refunds'; end if;
  insert into public.workspaces(name,mode) values('Fixed date fixture','simulation') returning id into w2;
  perform public.seed_demo_history(w2, '2026-11-01');
  if (select gross_minor from public.get_monthly_totals(w2) where month_start='2026-10-01') <> '25000' then raise exception 'fixed month gross mismatch'; end if;
  if (select refund_minor from public.get_monthly_totals(w2) where month_start='2026-11-01') <> '5000' then raise exception 'fixed month refund mismatch'; end if;
  select * into result from public.enqueue_event(w,payload,1);
  if result.disposition <> 'queued' then raise exception 'expected queued'; end if;
  select * into result from public.enqueue_event(w,payload,1);
  if result.disposition <> 'duplicate' then raise exception 'expected duplicate'; end if;
  select * into result from public.enqueue_event(w,jsonb_set(payload,'{data,amount_minor}','26000'),1);
  if result.disposition <> 'conflict' then raise exception 'expected conflict'; end if;
  insert into public.processing_attempts(workspace_id,event_id,attempt_number,lease_token)
    values(w,result.event_id,1,gen_random_uuid());
  if (select count(*) from public.delivery_actions where workspace_id=w) <> 3 then raise exception 'expected three delivery actions'; end if;
  if (select count(*) from public.get_transaction_timeline(w)) <> 5 then raise exception 'timeline should include payment and refund rows'; end if;
  if (select count(*) from public.get_transaction_timeline(w,'all','failed')) <> 1 then raise exception 'failed status filter mismatch'; end if;
  if (select count(*) from public.get_transaction_timeline(w2,'refund','all','2026-11-01','2026-11-01')) <> 1 then raise exception 'Lisbon date boundary mismatch'; end if;
  insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    select w2, c.id, 'simulation', 'tie-' || series.n, 100, 'USD', 'succeeded', '2026-11-02T12:00:00Z'::timestamptz
    from (select id from public.customers where workspace_id=w2 order by id limit 1) c cross join generate_series(1,30) series(n);
  if (select count(*) from public.get_transaction_timeline(w2,'all','all',null,null,1)) <> 26 then raise exception 'first page lookahead mismatch'; end if;
  if (select count(*) from public.get_transaction_timeline(w2,'all','all',null,null,2)) <> 10 then raise exception 'second page mismatch'; end if;
  if exists (select row_id from (select * from public.get_transaction_timeline(w2,'all','all',null,null,1) limit 25) a
             intersect select row_id from public.get_transaction_timeline(w2,'all','all',null,null,2)) then raise exception 'pagination overlap'; end if;
  if has_function_privilege('authenticated','public.mark_recovery_heartbeat()','EXECUTE') then raise exception 'heartbeat writable by visitor'; end if;
  if has_function_privilege('authenticated','public.seed_demo_history(uuid,date)','EXECUTE') then raise exception 'seed helper callable by visitor'; end if;
  perform set_config('test.dashboard_workspace',w::text,true);
  perform set_config('test.dashboard_user',u::text,true);
  perform set_config('test.dashboard_outsider',outsider::text,true);
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('test.dashboard_user'),true);
do $$ begin
  if (select count(*) from public.delivery_actions where workspace_id=current_setting('test.dashboard_workspace')::uuid) <> 3 then raise exception 'member cannot view deliveries'; end if;
  if (select count(*) from public.get_transaction_timeline(current_setting('test.dashboard_workspace')::uuid)) <> 5 then raise exception 'member cannot view timeline'; end if;
  if (select count(*) from public.get_demo_attempts(current_setting('test.dashboard_workspace')::uuid)) <> 1 then raise exception 'member cannot view attempts'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('test.dashboard_outsider'),true);
do $$ begin
  if (select count(*) from public.delivery_actions where workspace_id=current_setting('test.dashboard_workspace')::uuid) <> 0 then raise exception 'delivery leakage'; end if;
  if (select count(*) from public.get_transaction_timeline(current_setting('test.dashboard_workspace')::uuid)) <> 0 then raise exception 'timeline leakage'; end if;
  if (select count(*) from public.get_demo_attempts(current_setting('test.dashboard_workspace')::uuid)) <> 0 then raise exception 'attempt leakage'; end if;
  if (select count(*) from public.get_recovery_health(current_setting('test.dashboard_workspace')::uuid)) <> 0 then raise exception 'heartbeat leakage'; end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub',current_setting('test.dashboard_user'),true);
do $$
declare v_workspace uuid := current_setting('test.dashboard_workspace')::uuid;
begin
  if public.reset_demo(v_workspace) <> 2 then raise exception 'reset did not increment generation'; end if;
  if (select count(*) from public.customers where workspace_id=v_workspace) <> 3
     or (select count(*) from public.payments where workspace_id=v_workspace) <> 3
     or (select count(*) from public.refunds where workspace_id=v_workspace) <> 2
     or (select count(*) from public.delivery_actions where workspace_id=v_workspace) <> 0 then
    raise exception 'reset seed or delivery cleanup mismatch';
  end if;
end $$;
rollback;
