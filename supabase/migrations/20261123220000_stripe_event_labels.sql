-- Activity displays Stripe's original name. The worker uses the normalized event_type.
alter table public.event_inbox add column stripe_event_type text
  check (stripe_event_type is null or (source='stripe_test' and (
    (event_type='payment.succeeded' and stripe_event_type='payment_intent.succeeded') or
    (event_type='refund.succeeded' and stripe_event_type in ('refund.created','refund.updated'))
  )));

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

create or replace function public.get_stripe_activity(p_workspace_id uuid)
returns table(event_id uuid, external_event_id text, event_type text, external_payment_id text,
              amount_minor text, status text, received_at timestamptz, attempt_count integer)
language sql stable security definer set search_path = '' as $$
  select e.id, e.external_event_id,
         coalesce(e.stripe_event_type, case when e.event_type='payment.succeeded'
             then 'payment_intent.succeeded' else e.event_type end),
         e.payload->'data'->>'external_payment_id',
         e.payload->'data'->>'amount_minor', e.status, e.received_at, e.attempt_count
  from public.event_inbox e
  where e.workspace_id = p_workspace_id and e.source = 'stripe_test'
    and ((select auth.role()) = 'service_role' or exists (
      select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid())
    ))
  order by e.received_at desc, e.id desc limit 50;
$$;
