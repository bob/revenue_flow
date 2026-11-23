-- Existing refund rows were only ever written for successful refunds.
alter table public.refunds add column status text not null default 'succeeded'
  check (status in ('succeeded','canceled','failed'));
alter table public.event_inbox drop constraint event_inbox_event_type_check,
  drop constraint event_inbox_check1;
alter table public.event_inbox add constraint event_inbox_event_type_check check (
  event_type in ('payment.succeeded','payment.failed','refund.succeeded') or
  (source='stripe_test' and event_type in ('refund.canceled','refund.failed'))
);
alter table public.event_inbox add constraint stripe_event_type_matches_inbox check (
  stripe_event_type is null or (source='stripe_test' and (
    (event_type='payment.succeeded' and stripe_event_type='payment_intent.succeeded') or
    (event_type in ('refund.succeeded','refund.canceled','refund.failed')
      and stripe_event_type in ('refund.created','refund.updated')) or
    (event_type in ('refund.canceled','refund.failed') and stripe_event_type='refund.failed')
  ))
);

create or replace function public.enqueue_stripe_event(p_event jsonb)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path='' as $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  g bigint; inserted uuid; existing public.event_inbox%rowtype; t text; amount numeric; result text;
  original_type text := p_event->>'stripe_event_type';
begin
  -- Keep the canonical payload identical to pre-upgrade deliveries.
  p_event := p_event - 'stripe_event_type';
  t := p_event->>'event_type';
  if jsonb_typeof(p_event) is distinct from 'object'
    or p_event->>'source' is distinct from 'stripe_test'
    or t is null or t not in ('payment.succeeded','refund.succeeded','refund.canceled','refund.failed')
    or coalesce(p_event->>'external_event_id','') !~ '^evt_[A-Za-z0-9]+$'
    or coalesce(p_event->'data'->>'external_payment_id','') !~ '^pi_[A-Za-z0-9]+$'
    or (t <> 'payment.succeeded' and coalesce(p_event->'data'->>'external_refund_id','') !~ '^re_[A-Za-z0-9]+$')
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
  -- Holding the workspace lock also orders this delivery against a reset.
  if exists (select 1 from public.cleared_stripe_payments
             where payment_hash = sha256(convert_to(p_event->'data'->>'external_payment_id','UTF8'))) then
    return query select null::uuid,'cleared'::text;
    return;
  end if;
  insert into public.event_inbox(workspace_id,generation,source,external_event_id,event_type,stripe_event_type,payload,payload_hash)
  values(w,g,'stripe_test',p_event->>'external_event_id',t,original_type,p_event,md5(p_event::text))
  on conflict (workspace_id,generation,source,external_event_id) do nothing returning id into inserted;
  if inserted is not null then
    result := 'queued';
  else
    select * into strict existing from public.event_inbox e where e.workspace_id=w and e.generation=g
      and e.source='stripe_test' and e.external_event_id=p_event->>'external_event_id' for update;
    inserted := existing.id;
    if existing.payload <> p_event or (original_type is not null and existing.stripe_event_type is not null
                                       and existing.stripe_event_type <> original_type) then
      result := 'conflict';
    else
      result := 'duplicate';
      if existing.stripe_event_type is null and original_type is not null then
        update public.event_inbox set stripe_event_type=original_type where id=existing.id;
      end if;
    end if;
  end if;
  insert into public.delivery_actions(workspace_id,event_id,outcome) values(w,inserted,result);
  return query select inserted,result;
end $$;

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
      and (e.source <> 'stripe_test' or e.event_type not in ('refund.succeeded','refund.canceled','refund.failed') or exists (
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

create or replace function public.apply_event(p_event_id uuid,p_lease_token uuid)
returns table(payment_id uuid,outcome text)
language plpgsql security definer set search_path='' as $$
declare
  e public.event_inbox%rowtype; w uuid; g bigint; customer uuid; p public.payments%rowtype;
  r public.refunds%rowtype; t timestamptz; amount bigint; total numeric; refund_status text;
begin
  select workspace_id into w from public.event_inbox where id=p_event_id;
  if not found then raise exception 'event_not_found'; end if;
  if w <> '71de171c-62a6-4a85-99da-14d554612e17'::uuid then
    return query select * from public.apply_simulation_event(p_event_id,p_lease_token); return;
  end if;
  select generation into g from public.workspaces where id=w and mode='stripe_test' for update;
  if not found then raise exception 'stripe_workspace_not_found'; end if;
  select * into e from public.event_inbox where id=p_event_id for update;
  if not found or e.source <> 'stripe_test' or e.generation <> g or e.status <> 'processing'
    or e.lease_token is distinct from p_lease_token or e.lease_expires_at <= clock_timestamp() then
    raise exception 'invalid_or_expired_lease';
  end if;
  t := (e.payload->>'occurred_at')::timestamptz;
  amount := (e.payload->'data'->>'amount_minor')::bigint;
  if e.event_type='payment.succeeded' then
    select id into customer from public.customers where workspace_id=w and external_customer_id='stripe_demo_customer';
    if not found then raise exception 'customer_not_found'; end if;
    insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    values(w,customer,'stripe_test',e.payload->'data'->>'external_payment_id',amount,'USD','succeeded',t)
    on conflict (workspace_id,source,external_payment_id) do nothing;
    select * into strict p from public.payments where workspace_id=w and source='stripe_test'
      and external_payment_id=e.payload->'data'->>'external_payment_id' for update;
    if p.amount_minor<>amount or p.customer_id<>customer or p.status<>'succeeded' then raise exception 'payment_identity_conflict'; end if;
  elsif e.event_type in ('refund.succeeded','refund.canceled','refund.failed') then
    refund_status := split_part(e.event_type,'.',2);
    select * into p from public.payments where workspace_id=w and source='stripe_test'
      and external_payment_id=e.payload->'data'->>'external_payment_id' and status='succeeded' for update;
    if not found then raise exception 'payment_not_found'; end if;
    select * into r from public.refunds where workspace_id=w and source='stripe_test'
      and external_refund_id=e.payload->'data'->>'external_refund_id';
    if found then
      if r.payment_id<>p.id or r.amount_minor<>amount then raise exception 'refund_identity_conflict'; end if;
      -- A stale success must never undo a reversal. Canceled is the most
      -- specific terminal outcome when Stripe reports a merchant cancellation.
      if (r.status='succeeded' and refund_status in ('canceled','failed'))
         or (r.status='failed' and refund_status='canceled') then
        update public.refunds set status=refund_status where id=r.id;
      end if;
    else
      if refund_status='succeeded' then
        select coalesce(sum(rf.amount_minor),0) into total from public.refunds rf
          where rf.workspace_id=w and rf.payment_id=p.id and rf.status='succeeded';
        if total+amount>p.amount_minor then raise exception 'over_refund'; end if;
      end if;
      insert into public.refunds(workspace_id,payment_id,source,external_refund_id,amount_minor,occurred_at,status)
      values(w,p.id,'stripe_test',e.payload->'data'->>'external_refund_id',amount,t,refund_status);
    end if;
  else raise exception 'invalid_event_type'; end if;
  update public.event_inbox set status='processed',processed_at=now(),lease_token=null,lease_expires_at=null where id=e.id;
  update public.processing_attempts as a set outcome='processed',finished_at=now()
    where a.event_id=e.id and a.lease_token=p_lease_token and a.outcome='started';
  return query select p.id,'processed'::text;
end $$;

create or replace function public.get_dashboard_totals(p_workspace_id uuid)
returns table(gross_minor text, refund_minor text, net_minor text, payment_count text)
language sql stable security invoker set search_path = '' as $$
  with p as (
    select coalesce(sum(amount_minor),0) as gross, count(*) as n
    from public.payments where workspace_id=p_workspace_id and status='succeeded'
  ), r as (
    select coalesce(sum(amount_minor),0) as total
    from public.refunds where workspace_id=p_workspace_id and status='succeeded'
  )
  select p.gross::text,r.total::text,(p.gross-r.total)::text,p.n::text from p cross join r;
$$;

create or replace function public.get_monthly_totals(p_workspace_id uuid)
returns table(month_start date, gross_minor text, refund_minor text, net_minor text)
language sql stable security invoker set search_path = '' as $$
  with p as (
    select date_trunc('month',occurred_at at time zone 'Europe/Lisbon')::date as m,
           sum(amount_minor) as total
    from public.payments where workspace_id=p_workspace_id and status='succeeded' group by 1
  ), r as (
    select date_trunc('month',occurred_at at time zone 'Europe/Lisbon')::date as m,
           sum(amount_minor) as total
    from public.refunds where workspace_id=p_workspace_id and status='succeeded' group by 1
  )
  select coalesce(p.m,r.m),coalesce(p.total,0)::text,coalesce(r.total,0)::text,
         (coalesce(p.total,0)-coalesce(r.total,0))::text
  from p full join r on p.m=r.m order by 1;
$$;

create or replace function public.get_transaction_timeline(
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
      select 'refund'::text, r.id, r.occurred_at, r.amount_minor::text, r.status,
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

drop function public.get_stripe_activity(uuid);
create function public.get_stripe_activity(p_workspace_id uuid)
returns table(event_id uuid, external_event_id text, event_type text, external_payment_id text,
              amount_minor text, status text, received_at timestamptz, attempt_count integer, refund_status text)
language sql stable security definer set search_path = '' as $$
  select e.id, e.external_event_id,
         coalesce(e.stripe_event_type, case when e.event_type='payment.succeeded'
             then 'payment_intent.succeeded' else e.event_type end),
         e.payload->'data'->>'external_payment_id',
         e.payload->'data'->>'amount_minor', e.status, e.received_at, e.attempt_count,
         case when e.event_type like 'refund.%' then split_part(e.event_type,'.',2) end
  from public.event_inbox e
  where e.workspace_id = p_workspace_id and e.source = 'stripe_test'
    and ((select auth.role()) = 'service_role' or exists (
      select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid())
    ))
  order by e.received_at desc, e.id desc limit 50;
$$;
revoke all on function public.get_stripe_activity(uuid) from public, anon, authenticated;
grant execute on function public.get_stripe_activity(uuid) to authenticated, service_role;
