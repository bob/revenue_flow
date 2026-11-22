-- Local Stripe sandbox demo. It shares the existing n8n inbox and worker, but
-- has its own isolated workspace and accepts only normalized test events.
alter table public.event_inbox drop constraint event_inbox_source_check;
alter table public.event_inbox add constraint event_inbox_source_check check (source in ('simulation','stripe_test'));
alter table public.payments drop constraint payments_source_check;
alter table public.payments add constraint payments_source_check check (source in ('simulation','stripe_test'));
alter table public.refunds drop constraint refunds_source_check;
alter table public.refunds add constraint refunds_source_check check (source in ('simulation','stripe_test'));

insert into public.workspaces(id,name,mode,currency)
values ('71de171c-62a6-4a85-99da-14d554612e17','Local Stripe sandbox','stripe_test','USD')
on conflict (id) do nothing;
insert into public.customers(workspace_id,external_customer_id,name)
values ('71de171c-62a6-4a85-99da-14d554612e17','stripe_demo_customer','Stripe test customer')
on conflict (workspace_id,external_customer_id) do nothing;

create function public.enqueue_stripe_demo_event(p_event jsonb)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path='' as $$
declare
  w constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
  g bigint; inserted uuid; existing public.event_inbox%rowtype; t text; amount numeric;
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
      raise exception 'invalid_stripe_demo_event';
  end if;
  amount := (p_event->'data'->>'amount_minor')::numeric;
  if amount <> trunc(amount) or amount < 1 or amount > 1000000000000 then raise exception 'invalid_amount'; end if;
  perform (p_event->>'occurred_at')::timestamptz;
  select generation into g from public.workspaces where id=w and mode='stripe_test' for share;
  if not found then raise exception 'stripe_workspace_not_found'; end if;
  insert into public.event_inbox(workspace_id,generation,source,external_event_id,event_type,payload,payload_hash)
  values(w,g,'stripe_test',p_event->>'external_event_id',t,p_event,md5(p_event::text))
  on conflict (workspace_id,generation,source,external_event_id) do nothing returning id into inserted;
  if inserted is not null then return query select inserted,'queued'::text; return; end if;
  select * into strict existing from public.event_inbox e where e.workspace_id=w and e.generation=g
    and e.source='stripe_test' and e.external_event_id=p_event->>'external_event_id';
  return query select existing.id, case when existing.payload=p_event then 'duplicate' else 'conflict' end;
end $$;
revoke all on function public.enqueue_stripe_demo_event(jsonb) from public,anon,authenticated;
grant execute on function public.enqueue_stripe_demo_event(jsonb) to service_role;

-- Preserve the existing simulation implementation unchanged.
alter function public.apply_event(uuid,uuid) rename to apply_simulation_event;
revoke all on function public.apply_simulation_event(uuid,uuid) from public,anon,authenticated,service_role;
create function public.apply_event(p_event_id uuid,p_lease_token uuid)
returns table(payment_id uuid,outcome text)
language plpgsql security definer set search_path='' as $$
declare
  e public.event_inbox%rowtype; w uuid; g bigint; customer uuid; p public.payments%rowtype;
  r public.refunds%rowtype; t timestamptz; amount bigint; total numeric;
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
  elsif e.event_type='refund.succeeded' then
    select * into p from public.payments where workspace_id=w and source='stripe_test'
      and external_payment_id=e.payload->'data'->>'external_payment_id' and status='succeeded' for update;
    if not found then raise exception 'payment_not_found'; end if;
    select * into r from public.refunds where workspace_id=w and source='stripe_test'
      and external_refund_id=e.payload->'data'->>'external_refund_id';
    if found then
      if r.payment_id<>p.id or r.amount_minor<>amount then raise exception 'refund_identity_conflict'; end if;
    else
      select coalesce(sum(rf.amount_minor),0) into total from public.refunds rf where rf.workspace_id=w and rf.payment_id=p.id;
      if total+amount>p.amount_minor then raise exception 'over_refund'; end if;
      insert into public.refunds(workspace_id,payment_id,source,external_refund_id,amount_minor,occurred_at)
      values(w,p.id,'stripe_test',e.payload->'data'->>'external_refund_id',amount,t);
    end if;
  else raise exception 'invalid_event_type'; end if;
  update public.event_inbox set status='processed',processed_at=now(),lease_token=null,lease_expires_at=null where id=e.id;
  update public.processing_attempts set outcome='processed',finished_at=now()
    where event_id=e.id and lease_token=p_lease_token and outcome='started';
  return query select p.id,'processed'::text;
end $$;
revoke all on function public.apply_event(uuid,uuid) from public,anon,authenticated;
grant execute on function public.apply_event(uuid,uuid) to service_role;
