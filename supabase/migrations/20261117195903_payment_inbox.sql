-- Lesson 03: local, successful-payment slice only. Do not use for live payments.
-- Later lessons add refunds, recovery, production roles and public-safe activity.

create table public.event_inbox (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  generation bigint not null check (generation > 0),
  source text not null check (source = 'simulation'),
  external_event_id text not null check (length(btrim(external_event_id)) between 1 and 200),
  event_type text not null check (event_type = 'payment.succeeded'),
  payload jsonb not null,
  payload_hash text not null,
  status text not null default 'pending' check (status in ('pending', 'processing', 'processed')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  lease_token uuid,
  lease_expires_at timestamptz,
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  unique (workspace_id, generation, source, external_event_id),
  unique (workspace_id, id),
  check ((status = 'processing' and lease_token is not null and lease_expires_at is not null)
      or (status <> 'processing' and lease_token is null and lease_expires_at is null))
);
create index event_inbox_pending_idx on public.event_inbox (received_at) where status = 'pending';

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  customer_id uuid not null,
  source text not null check (source = 'simulation'),
  external_payment_id text not null check (length(btrim(external_payment_id)) between 1 and 200),
  amount_minor bigint not null check (amount_minor between 1 and 1000000000000),
  currency text not null check (currency = 'USD'),
  status text not null check (status = 'succeeded'),
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (workspace_id, source, external_payment_id),
  unique (workspace_id, id),
  foreign key (workspace_id, customer_id) references public.customers(workspace_id, id)
);
create index payments_workspace_occurred_idx on public.payments (workspace_id, occurred_at desc);

create table public.processing_attempts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  event_id uuid not null,
  attempt_number integer not null check (attempt_number > 0),
  lease_token uuid not null,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  outcome text not null default 'started' check (outcome in ('started', 'processed')),
  foreign key (workspace_id, event_id) references public.event_inbox(workspace_id, id) on delete cascade,
  unique (event_id, attempt_number)
);

alter table public.event_inbox enable row level security;
alter table public.payments enable row level security;
alter table public.processing_attempts enable row level security;
revoke all on public.event_inbox, public.payments, public.processing_attempts from public, anon, authenticated;
grant select on public.payments to authenticated;
grant all on public.event_inbox, public.payments, public.processing_attempts to service_role;
create policy payments_read_as_member on public.payments for select to authenticated
  using (exists (select 1 from public.workspace_members m
                 where m.workspace_id = payments.workspace_id and m.user_id = (select auth.uid())));

-- Trusted server only. The server must verify membership before invoking it.
-- jsonb equality, not the non-cryptographic fingerprint, decides duplicates.
create function public.enqueue_event(p_workspace_id uuid, p_event jsonb)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path = '' as $$
declare
  v_generation bigint;
  v_inserted uuid;
  v_existing public.event_inbox%rowtype;
  v_amount numeric;
begin
  if p_event is null or jsonb_typeof(p_event) <> 'object'
     or p_event->>'schema_version' is distinct from '1'
     or p_event->>'source' is distinct from 'simulation'
     or p_event->>'event_type' is distinct from 'payment.succeeded'
     or jsonb_typeof(p_event->'data') is distinct from 'object'
     or coalesce(length(btrim(p_event->>'external_event_id')),0) not between 1 and 200
     or coalesce(length(btrim(p_event->'data'->>'external_payment_id')),0) not between 1 and 200
     or coalesce(length(btrim(p_event->'data'->>'external_customer_id')),0) not between 1 and 200
     or p_event->'data'->>'currency' is distinct from 'USD'
     or jsonb_typeof(p_event->'data'->'amount_minor') is distinct from 'number'
     or coalesce(p_event->>'occurred_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
  then raise exception 'invalid_event' using errcode = '22023'; end if;
  v_amount := (p_event->'data'->>'amount_minor')::numeric;
  if v_amount <> trunc(v_amount) or v_amount < 1 or v_amount > 1000000000000 then
    raise exception 'invalid_amount' using errcode = '22023';
  end if;
  -- Check the timestamp can actually be parsed, not just its shape.
  perform (p_event->>'occurred_at')::timestamptz;
  select generation into v_generation from public.workspaces
    where id = p_workspace_id and mode = 'simulation' for share;
  if not found then raise exception 'workspace_not_found' using errcode = '22023'; end if;
  insert into public.event_inbox (workspace_id, generation, source, external_event_id, event_type, payload, payload_hash)
  values (p_workspace_id, v_generation, 'simulation', p_event->>'external_event_id', 'payment.succeeded', p_event, md5(p_event::text))
  on conflict (workspace_id, generation, source, external_event_id) do nothing
  returning id into v_inserted;
  if v_inserted is not null then return query select v_inserted, 'queued'::text; return; end if;
  select * into strict v_existing from public.event_inbox e
    where e.workspace_id = p_workspace_id and e.generation = v_generation
      and e.source = 'simulation' and e.external_event_id = p_event->>'external_event_id';
  if v_existing.payload = p_event then return query select v_existing.id, 'duplicate'::text;
  else return query select v_existing.id, 'conflict'::text; end if;
end $$;

-- Worker only. SKIP LOCKED lets simultaneous workers claim different rows.
create function public.claim_events(p_limit integer default 1)
returns table(event_id uuid, lease_token uuid)
language plpgsql security definer set search_path = '' as $$
begin
  if p_limit is null or p_limit not between 1 and 25 then raise exception 'invalid_batch_size'; end if;
  return query
  with chosen as (
    select e.id from public.event_inbox e where e.status = 'pending'
    order by e.received_at, e.id for update skip locked limit p_limit
  ), claimed as (
    update public.event_inbox e set status = 'processing', lease_token = gen_random_uuid(),
      lease_expires_at = clock_timestamp() + interval '5 minutes', attempt_count = e.attempt_count + 1
    from chosen where e.id = chosen.id returning e.id, e.workspace_id, e.attempt_count, e.lease_token
  ), attempts as (
    insert into public.processing_attempts(workspace_id, event_id, attempt_number, lease_token)
    select c.workspace_id, c.id, c.attempt_count, c.lease_token from claimed c returning processing_attempts.event_id
  )
  select c.id, c.lease_token from claimed c join attempts a on a.event_id = c.id;
end $$;

-- Worker only. Payment creation and processed status commit as one transaction.
create function public.apply_event(p_event_id uuid, p_lease_token uuid)
returns table(payment_id uuid, outcome text)
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.event_inbox%rowtype;
  v_customer uuid;
  v_payment public.payments%rowtype;
  v_workspace_id uuid;
  v_generation bigint;
begin
  -- Lock workspace before the inbox row; later reset will use the same order.
  select e.workspace_id into v_workspace_id from public.event_inbox e where e.id = p_event_id;
  if not found then raise exception 'event_not_found'; end if;
  select w.generation into v_generation from public.workspaces w where w.id = v_workspace_id for update;
  if not found then raise exception 'workspace_not_found'; end if;
  select * into v_event from public.event_inbox e where e.id = p_event_id for update;
  if not found or v_event.generation <> v_generation or v_event.status <> 'processing'
     or v_event.lease_token is distinct from p_lease_token
     or v_event.lease_expires_at <= clock_timestamp() then
    raise exception 'invalid_or_expired_lease';
  end if;
  select c.id into v_customer from public.customers c
    where c.workspace_id = v_event.workspace_id and c.external_customer_id = v_event.payload->'data'->>'external_customer_id';
  if not found then raise exception 'customer_not_found'; end if;
  insert into public.payments(workspace_id, customer_id, source, external_payment_id, amount_minor, currency, status, occurred_at)
  values (v_event.workspace_id, v_customer, v_event.source, v_event.payload->'data'->>'external_payment_id',
          (v_event.payload->'data'->>'amount_minor')::bigint, 'USD', 'succeeded', (v_event.payload->>'occurred_at')::timestamptz)
  on conflict (workspace_id, source, external_payment_id) do nothing;
  select * into strict v_payment from public.payments p
    where p.workspace_id = v_event.workspace_id and p.source = v_event.source
      and p.external_payment_id = v_event.payload->'data'->>'external_payment_id';
  if v_payment.customer_id <> v_customer or v_payment.amount_minor <> (v_event.payload->'data'->>'amount_minor')::bigint
     or v_payment.currency <> 'USD' or v_payment.occurred_at <> (v_event.payload->>'occurred_at')::timestamptz then
    raise exception 'payment_identity_conflict';
  end if;
  update public.event_inbox set status = 'processed', processed_at = now(), lease_token = null, lease_expires_at = null where id = v_event.id;
  update public.processing_attempts as a set outcome = 'processed', finished_at = now()
    where a.event_id = v_event.id and a.lease_token = p_lease_token and a.outcome = 'started';
  return query select v_payment.id, 'processed'::text;
end $$;

-- User-scoped reporting uses the caller's RLS, not a privileged definer.
create function public.get_revenue_summary(p_workspace_id uuid)
returns table(gross_minor numeric, payment_count bigint)
language sql stable security invoker set search_path = '' as $$
  select coalesce(sum(p.amount_minor), 0), count(*) from public.payments p
  where p.workspace_id = p_workspace_id and p.status = 'succeeded';
$$;

revoke all on function public.enqueue_event(uuid,jsonb) from public, anon, authenticated;
revoke all on function public.claim_events(integer) from public, anon, authenticated;
revoke all on function public.apply_event(uuid,uuid) from public, anon, authenticated;
revoke all on function public.get_revenue_summary(uuid) from public, anon, authenticated;
grant execute on function public.enqueue_event(uuid,jsonb) to service_role;
grant execute on function public.claim_events(integer) to service_role;
grant execute on function public.apply_event(uuid,uuid) to service_role;
grant execute on function public.get_revenue_summary(uuid) to authenticated, service_role;
