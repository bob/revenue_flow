-- The existing Stripe workspace already owns the sandbox ledger and its inbox.
-- Record delivery and deduplication outcomes in the same transaction as intake.
drop function public.enqueue_stripe_demo_event(jsonb);
create function public.enqueue_stripe_event(p_event jsonb)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path='' as $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  g bigint; inserted uuid; existing public.event_inbox%rowtype; t text; amount numeric; result text;
begin
  t := p_event->>'event_type';
  if jsonb_typeof(p_event) is distinct from 'object'
    or p_event->>'source' is distinct from 'stripe_test'
    or t is null or t not in ('payment.succeeded','refund.succeeded')
    or coalesce(p_event->>'external_event_id','') !~ '^evt_[A-Za-z0-9]+$'
    or coalesce(p_event->'data'->>'external_payment_id','') !~ '^pi_[A-Za-z0-9]+$'
    or (t='refund.succeeded' and coalesce(p_event->'data'->>'external_refund_id','') !~ '^re_[A-Za-z0-9]+$')
    or p_event->'data'->>'currency' is distinct from 'USD'
    or jsonb_typeof(p_event->'data'->'amount_minor') is distinct from 'number'
    or p_event->>'occurred_at' is null then
      raise exception 'invalid_stripe_event';
  end if;
  amount := (p_event->'data'->>'amount_minor')::numeric;
  if amount <> trunc(amount) or amount < 1 or amount > 1000000000000 then raise exception 'invalid_amount'; end if;
  perform (p_event->>'occurred_at')::timestamptz;
  select generation into g from public.workspaces where id=w and mode='stripe_test' for share;
  if not found then raise exception 'stripe_workspace_not_found'; end if;
  insert into public.event_inbox(workspace_id,generation,source,external_event_id,event_type,payload,payload_hash)
  values(w,g,'stripe_test',p_event->>'external_event_id',t,p_event,md5(p_event::text))
  on conflict (workspace_id,generation,source,external_event_id) do nothing returning id into inserted;
  if inserted is not null then
    result := 'queued';
  else
    select * into strict existing from public.event_inbox e where e.workspace_id=w and e.generation=g
      and e.source='stripe_test' and e.external_event_id=p_event->>'external_event_id';
    inserted := existing.id;
    result := case when existing.payload=p_event then 'duplicate' else 'conflict' end;
  end if;
  insert into public.delivery_actions(workspace_id,event_id,outcome) values(w,inserted,result);
  return query select inserted,result;
end $$;
revoke all on function public.enqueue_stripe_event(jsonb) from public,anon,authenticated;
grant execute on function public.enqueue_stripe_event(jsonb) to service_role;

-- Each existing inbox row establishes its first successful intake.
insert into public.delivery_actions(workspace_id,event_id,outcome,created_at)
select workspace_id,id,'queued',received_at from public.event_inbox where source='stripe_test';

-- Disable the retired visitor seed/reset entry points, including direct RPC calls.
revoke execute on function public.provision_demo(), public.reset_demo(uuid) from authenticated;

create or replace function public.claim_events(p_limit integer default 1)
returns table(event_id uuid, lease_token uuid)
language plpgsql security definer set search_path = '' as $$
declare v_event public.event_inbox%rowtype; v_token uuid;
begin
  if p_limit is null or p_limit not between 1 and 25 then raise exception 'invalid_batch_size'; end if;
  for v_event in
    select e.* from public.event_inbox e
    where (e.status='pending' or (e.status='retry_wait' and e.next_attempt_at <= clock_timestamp())
      or (e.status='processing' and e.lease_expires_at <= clock_timestamp()))
      -- Stripe may deliver a refund first. Leave it pending without consuming a
      -- processing attempt until the corresponding payment has been committed.
      and (e.source <> 'stripe_test' or e.event_type <> 'refund.succeeded' or exists (
        select 1 from public.payments p where p.workspace_id=e.workspace_id and p.source=e.source
          and p.external_payment_id=e.payload->'data'->>'external_payment_id' and p.status='succeeded'
      ))
    order by e.received_at,e.id for update skip locked limit p_limit
  loop
    if v_event.status='processing' then
      update public.processing_attempts a set outcome='expired', finished_at=now()
        where a.event_id=v_event.id and a.lease_token=v_event.lease_token and a.outcome='started';
    end if;
    if v_event.attempt_count >= 5 then
      update public.event_inbox e set status='dead',lease_token=null,lease_expires_at=null,
        next_attempt_at=null,last_error_code='ATTEMPTS_EXHAUSTED' where e.id=v_event.id;
      continue;
    end if;
    v_token := gen_random_uuid();
    update public.event_inbox e set status='processing', lease_token=v_token,
      lease_expires_at=clock_timestamp()+interval '5 minutes', next_attempt_at=null,
      attempt_count=e.attempt_count+1 where e.id=v_event.id;
    insert into public.processing_attempts(workspace_id,event_id,attempt_number,lease_token)
      values(v_event.workspace_id,v_event.id,v_event.attempt_count+1,v_token);
    event_id:=v_event.id; lease_token:=v_token; return next;
  end loop;
end $$;

drop function public.get_transaction_timeline(uuid,text,text,date,date,integer,uuid);
create function public.get_transaction_timeline(
  p_workspace_id uuid, p_type text default 'all', p_status text default 'all',
  p_start date default null, p_end date default null, p_page integer default 1,
  p_customer_id uuid default null
) returns table(row_type text, row_id uuid, occurred_at timestamptz, amount_minor text, status text, external_id text, external_payment_id text)
language plpgsql stable security invoker set search_path = '' as $$
begin
  if p_type not in ('all','payment','refund') or p_status not in ('all','succeeded','failed')
    or p_type is null or p_status is null or p_page is null or p_page not between 1 and 400
    or (p_start is not null and p_end is not null and p_start > p_end) then
    raise exception 'invalid_filter' using errcode = '22023';
  end if;
  return query
    select t.row_type, t.row_id, t.occurred_at, t.amount_minor, t.status, t.external_id, t.external_payment_id from (
      select 'payment'::text as row_type, p.id as row_id, p.occurred_at,
        p.amount_minor::text as amount_minor, p.status::text as status,
        p.external_payment_id as external_id, p.external_payment_id
      from public.payments p where p.workspace_id = p_workspace_id
        and (p_customer_id is null or p.customer_id = p_customer_id)
        and p_type in ('all','payment') and (p_status = 'all' or p.status = p_status)
      union all
      select 'refund'::text, r.id, r.occurred_at, r.amount_minor::text, 'succeeded'::text,
        r.external_refund_id, p.external_payment_id
      from public.refunds r join public.payments p on p.workspace_id = r.workspace_id and p.id = r.payment_id
      where r.workspace_id = p_workspace_id and (p_customer_id is null or p.customer_id = p_customer_id)
        and p_type in ('all','refund') and p_status = 'all'
    ) t
    where (p_start is null or t.occurred_at >= (p_start::timestamp at time zone 'Europe/Lisbon'))
      and (p_end is null or t.occurred_at < ((p_end + 1)::timestamp at time zone 'Europe/Lisbon'))
    order by t.occurred_at desc, t.row_type desc, t.row_id desc
    limit 26 offset (p_page - 1) * 25;
end $$;
revoke all on function public.get_transaction_timeline(uuid,text,text,date,date,integer,uuid) from public, anon, authenticated;
grant execute on function public.get_transaction_timeline(uuid,text,text,date,date,integer,uuid) to authenticated, service_role;

-- Expose only the fields displayed in Activity. Members use their RLS session;
-- the server also reads this report for the private loopback console.
create function public.get_stripe_activity(p_workspace_id uuid)
returns table(event_id uuid, external_event_id text, event_type text, external_payment_id text,
              amount_minor text, status text, received_at timestamptz, attempt_count integer)
language sql stable security definer set search_path = '' as $$
  select e.id, e.external_event_id, e.event_type, e.payload->'data'->>'external_payment_id',
         e.payload->'data'->>'amount_minor', e.status, e.received_at, e.attempt_count
  from public.event_inbox e
  where e.workspace_id = p_workspace_id and e.source = 'stripe_test'
    and ((select auth.role()) = 'service_role' or exists (
      select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid())
    ))
  order by e.received_at desc, e.id desc limit 50;
$$;
revoke all on function public.get_stripe_activity(uuid) from public, anon, authenticated;
grant execute on function public.get_stripe_activity(uuid) to authenticated, service_role;

create or replace function public.get_demo_attempts(p_workspace_id uuid)
returns table(event_id uuid, attempt_number integer, started_at timestamptz, finished_at timestamptz, outcome text)
language sql stable security definer set search_path = '' as $$
  select a.event_id, a.attempt_number, a.started_at, a.finished_at, a.outcome
  from public.processing_attempts a
  where a.workspace_id = p_workspace_id
    and ((select auth.role()) = 'service_role' or exists (select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid())))
  order by a.started_at desc, a.id desc limit 100;
$$;
revoke all on function public.get_demo_attempts(uuid) from public, anon, authenticated;
grant execute on function public.get_demo_attempts(uuid) to authenticated, service_role;

create or replace function public.get_recovery_health(p_workspace_id uuid)
returns table(checked_at timestamptz, fresh boolean)
language sql stable security definer set search_path = '' as $$
  select h.checked_at, h.checked_at >= now() - interval '3 minutes'
  from public.recovery_heartbeat h where h.singleton
    and ((select auth.role()) = 'service_role' or exists (
      select 1 from public.workspace_members m where m.workspace_id=p_workspace_id and m.user_id=(select auth.uid())
    ));
$$;
grant execute on function public.get_recovery_health(uuid) to service_role;
