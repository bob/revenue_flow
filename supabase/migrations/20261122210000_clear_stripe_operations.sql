-- Remember only fingerprints so Stripe retries and later refunds for a cleared
-- PaymentIntent cannot bring its operations back into the demo.
create table public.cleared_stripe_payments (payment_hash bytea primary key);
alter table public.cleared_stripe_payments enable row level security;
revoke all on public.cleared_stripe_payments from public, anon, authenticated, service_role;

create or replace function public.enqueue_stripe_event(p_event jsonb)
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
  -- Holding the workspace lock also orders this delivery against a reset.
  if exists (select 1 from public.cleared_stripe_payments
             where payment_hash = sha256(convert_to(p_event->'data'->>'external_payment_id','UTF8'))) then
    return query select null::uuid,'cleared'::text;
    return;
  end if;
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

create function public.clear_stripe_operations(p_expected_generation bigint)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  workspace constant uuid := '71de171c-62a6-4a85-99da-14d554612e17';
begin
  if (select auth.role()) is distinct from 'service_role' and not exists (
    select 1 from public.workspace_members m
    where m.workspace_id=workspace and m.user_id=(select auth.uid()) and m.role='owner'
  ) then
    raise insufficient_privilege using message='Stripe workspace owner required';
  end if;

  -- Serialize with webhook intake and worker application. A retried request
  -- from the previous demo must not delete the next demo's operations.
  update public.workspaces set generation=generation+1
    where id=workspace and mode='stripe_test' and generation=p_expected_generation;
  if not found then return false; end if;

  insert into public.cleared_stripe_payments(payment_hash)
    select sha256(convert_to(ids.payment_id,'UTF8')) from (
      select p.external_payment_id as payment_id from public.payments p
        where p.workspace_id=workspace and p.source='stripe_test'
      union
      select e.payload->'data'->>'external_payment_id' from public.event_inbox e
        where e.workspace_id=workspace and e.source='stripe_test'
    ) ids
    on conflict do nothing;

  delete from public.refunds where workspace_id=workspace;
  delete from public.payments where workspace_id=workspace;
  -- Inbox deletion cascades to delivery actions and processing attempts.
  delete from public.event_inbox where workspace_id=workspace;
  return true;
end $$;
revoke all on function public.clear_stripe_operations(bigint) from public, anon, authenticated, service_role;
grant execute on function public.clear_stripe_operations(bigint) to authenticated, service_role;
