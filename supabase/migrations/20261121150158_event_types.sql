-- Lesson 06C: extend the simulation inbox for failed payments and refunds.
-- Apply after payment_inbox.sql, refunds.sql and recovery.sql.
alter table public.event_inbox drop constraint event_inbox_event_type_check;
alter table public.event_inbox add constraint event_inbox_event_type_check
  check (event_type in ('payment.succeeded','payment.failed','refund.succeeded'));
alter table public.payments drop constraint payments_status_check;
alter table public.payments add constraint payments_status_check check (status in ('succeeded','failed'));

create or replace function public.enqueue_event(p_workspace_id uuid, p_event jsonb)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path = '' as $$
declare
  v_generation bigint; v_inserted uuid; v_existing public.event_inbox%rowtype;
  v_amount numeric; v_type text;
begin
  v_type := p_event->>'event_type';
  if p_event is null or jsonb_typeof(p_event) <> 'object'
     or p_event->>'schema_version' is distinct from '1'
     or p_event->>'source' is distinct from 'simulation'
     or v_type is null or v_type not in ('payment.succeeded','payment.failed','refund.succeeded')
     or jsonb_typeof(p_event->'data') is distinct from 'object'
     or coalesce(length(btrim(p_event->>'external_event_id')),0) not between 1 and 200
     or coalesce(length(btrim(p_event->'data'->>'external_payment_id')),0) not between 1 and 200
     or p_event->'data'->>'currency' is distinct from 'USD'
     or jsonb_typeof(p_event->'data'->'amount_minor') is distinct from 'number'
     or coalesce(p_event->>'occurred_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
     or (v_type in ('payment.succeeded','payment.failed') and coalesce(length(btrim(p_event->'data'->>'external_customer_id')),0) not between 1 and 200)
     or (v_type='refund.succeeded' and coalesce(length(btrim(p_event->'data'->>'external_refund_id')),0) not between 1 and 200)
  then raise exception 'invalid_event' using errcode='22023'; end if;
  v_amount:=(p_event->'data'->>'amount_minor')::numeric;
  if v_amount <> trunc(v_amount) or v_amount < 1 or v_amount > 1000000000000 then
    raise exception 'invalid_amount' using errcode='22023';
  end if;
  perform (p_event->>'occurred_at')::timestamptz;
  select generation into v_generation from public.workspaces
    where id=p_workspace_id and mode='simulation' for share;
  if not found then raise exception 'workspace_not_found' using errcode='22023'; end if;
  insert into public.event_inbox(workspace_id,generation,source,external_event_id,event_type,payload,payload_hash)
    values(p_workspace_id,v_generation,'simulation',p_event->>'external_event_id',v_type,p_event,md5(p_event::text))
    on conflict (workspace_id,generation,source,external_event_id) do nothing returning id into v_inserted;
  if v_inserted is not null then return query select v_inserted,'queued'::text; return; end if;
  select * into strict v_existing from public.event_inbox e where e.workspace_id=p_workspace_id
    and e.generation=v_generation and e.source='simulation' and e.external_event_id=p_event->>'external_event_id';
  if v_existing.payload=p_event then return query select v_existing.id,'duplicate'::text;
  else return query select v_existing.id,'conflict'::text; end if;
end $$;

create or replace function public.apply_event(p_event_id uuid,p_lease_token uuid)
returns table(payment_id uuid,outcome text)
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.event_inbox%rowtype; v_customer uuid; v_payment public.payments%rowtype;
  v_workspace uuid; v_generation bigint; v_status text; v_time timestamptz;
begin
  select e.workspace_id into v_workspace from public.event_inbox e where e.id=p_event_id;
  if not found then raise exception 'event_not_found'; end if;
  select w.generation into v_generation from public.workspaces w where w.id=v_workspace for update;
  if not found then raise exception 'workspace_not_found'; end if;
  select * into v_event from public.event_inbox e where e.id=p_event_id for update;
  if not found or v_event.generation <> v_generation or v_event.status <> 'processing'
     or v_event.lease_token is distinct from p_lease_token or v_event.lease_expires_at <= clock_timestamp() then
    raise exception 'invalid_or_expired_lease';
  end if;
  v_time := (v_event.payload->>'occurred_at')::timestamptz;

  if v_event.event_type in ('payment.succeeded','payment.failed') then
    select c.id into v_customer from public.customers c where c.workspace_id=v_workspace
      and c.external_customer_id=v_event.payload->'data'->>'external_customer_id';
    if not found then raise exception 'customer_not_found'; end if;
    v_status := case when v_event.event_type='payment.succeeded' then 'succeeded' else 'failed' end;
    insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
      values(v_workspace,v_customer,'simulation',v_event.payload->'data'->>'external_payment_id',
        (v_event.payload->'data'->>'amount_minor')::bigint,'USD',v_status,v_time)
      on conflict (workspace_id,source,external_payment_id) do nothing;
    select * into strict v_payment from public.payments p where p.workspace_id=v_workspace and p.source='simulation'
      and p.external_payment_id=v_event.payload->'data'->>'external_payment_id' for update;
    if v_payment.customer_id <> v_customer or v_payment.amount_minor <> (v_event.payload->'data'->>'amount_minor')::bigint
       or v_payment.currency <> 'USD' then raise exception 'payment_identity_conflict'; end if;
    if v_payment.status='failed' and v_status='succeeded' then
      update public.payments p set status='succeeded',occurred_at=v_time where p.id=v_payment.id;
    elsif v_payment.status='succeeded' and v_status='succeeded' and v_payment.occurred_at <> v_time then
      raise exception 'payment_identity_conflict';
    end if;
    -- A failure received after success never downgrades the payment.
  elsif v_event.event_type='refund.succeeded' then
    select * into v_payment from public.payments p where p.workspace_id=v_workspace and p.source='simulation'
      and p.external_payment_id=v_event.payload->'data'->>'external_payment_id';
    if not found or v_payment.status <> 'succeeded' then raise exception 'payment_not_found'; end if;
    perform public.record_refund(v_workspace,v_payment.id,v_event.payload->'data'->>'external_refund_id',
      (v_event.payload->'data'->>'amount_minor')::bigint,v_time);
  else raise exception 'invalid_event_type'; end if;

  update public.event_inbox e set status='processed',processed_at=now(),lease_token=null,lease_expires_at=null where e.id=v_event.id;
  update public.processing_attempts a set outcome='processed',finished_at=now()
    where a.event_id=v_event.id and a.lease_token=p_lease_token and a.outcome='started';
  return query select v_payment.id,'processed'::text;
end $$;
