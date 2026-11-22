-- Dashboard completion for the private local simulation.
-- Delivery records contain metadata only, never payloads or lease tokens.
create table public.delivery_actions (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  event_id uuid not null,
  outcome text not null check (outcome in ('queued', 'duplicate', 'conflict')),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (workspace_id, event_id) references public.event_inbox(workspace_id, id) on delete cascade
);
create index delivery_actions_workspace_time_idx on public.delivery_actions(workspace_id, created_at desc, id desc);
alter table public.delivery_actions enable row level security;
revoke all on public.delivery_actions from public, anon, authenticated;
grant select on public.delivery_actions to authenticated;
grant all on public.delivery_actions to service_role;
create policy delivery_actions_read_as_member on public.delivery_actions for select to authenticated
  using (exists (select 1 from public.workspace_members m where m.workspace_id = delivery_actions.workspace_id and m.user_id = (select auth.uid())));

-- The generation lock covers both the enqueue and its delivery action.
create or replace function public.enqueue_event(p_workspace_id uuid, p_event jsonb, p_expected_generation bigint)
returns table(event_id uuid, disposition text)
language plpgsql security definer set search_path = '' as $$
declare v_generation bigint; v_id uuid; v_disposition text;
begin
  if p_expected_generation is null then raise exception 'expected_generation_required'; end if;
  select w.generation into v_generation from public.workspaces w
    where w.id = p_workspace_id and w.mode = 'simulation' for share;
  if not found then raise exception 'workspace_not_found'; end if;
  if v_generation <> p_expected_generation then raise exception 'stale_generation'; end if;
  select e.event_id, e.disposition into v_id, v_disposition
    from public.enqueue_event_unchecked_internal(p_workspace_id, p_event) e;
  insert into public.delivery_actions(workspace_id, event_id, outcome)
    values (p_workspace_id, v_id, v_disposition);
  return query select v_id, v_disposition;
end $$;

create function public.get_transaction_timeline(
  p_workspace_id uuid, p_type text default 'all', p_status text default 'all',
  p_start date default null, p_end date default null, p_page integer default 1,
  p_customer_id uuid default null
) returns table(row_type text, row_id uuid, occurred_at timestamptz, amount_minor text, status text)
language plpgsql stable security invoker set search_path = '' as $$
begin
  if p_type not in ('all','payment','refund') or p_status not in ('all','succeeded','failed')
    or p_type is null or p_status is null or p_page is null or p_page not between 1 and 400
    or (p_start is not null and p_end is not null and p_start > p_end) then
    raise exception 'invalid_filter' using errcode = '22023';
  end if;
  return query
    select t.row_type, t.row_id, t.occurred_at, t.amount_minor, t.status from (
      select 'payment'::text as row_type, p.id as row_id, p.occurred_at,
        p.amount_minor::text as amount_minor, p.status::text as status
      from public.payments p where p.workspace_id = p_workspace_id
        and (p_customer_id is null or p.customer_id = p_customer_id)
        and p_type in ('all','payment') and (p_status = 'all' or p.status = p_status)
      union all
      select 'refund'::text, r.id, r.occurred_at, r.amount_minor::text, 'succeeded'::text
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
grant execute on function public.get_transaction_timeline(uuid,text,text,date,date,integer,uuid) to authenticated;

create function public.get_demo_attempts(p_workspace_id uuid)
returns table(event_id uuid, attempt_number integer, started_at timestamptz, finished_at timestamptz, outcome text)
language sql stable security definer set search_path = '' as $$
  select a.event_id, a.attempt_number, a.started_at, a.finished_at, a.outcome
  from public.processing_attempts a
  where a.workspace_id = p_workspace_id
    and exists (select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid()))
  order by a.started_at desc, a.id desc limit 100;
$$;
revoke all on function public.get_demo_attempts(uuid) from public, anon, authenticated;
grant execute on function public.get_demo_attempts(uuid) to authenticated;

create table public.recovery_heartbeat (
  singleton boolean primary key default true check (singleton),
  checked_at timestamptz not null
);
revoke all on public.recovery_heartbeat from public, anon, authenticated;
grant all on public.recovery_heartbeat to service_role;
create function public.mark_recovery_heartbeat() returns void
language sql security definer set search_path = '' as $$
  insert into public.recovery_heartbeat(singleton, checked_at) values (true, clock_timestamp())
  on conflict (singleton) do update set checked_at = excluded.checked_at;
$$;
revoke all on function public.mark_recovery_heartbeat() from public, anon, authenticated;
grant execute on function public.mark_recovery_heartbeat() to service_role;
create function public.get_recovery_heartbeat(p_workspace_id uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select h.checked_at from public.recovery_heartbeat h
  where exists (select 1 from public.workspace_members m where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid()));
$$;
revoke all on function public.get_recovery_heartbeat(uuid) from public, anon, authenticated;
grant execute on function public.get_recovery_heartbeat(uuid) to authenticated;
create function public.get_recovery_health(p_workspace_id uuid)
returns table(checked_at timestamptz, fresh boolean)
language sql stable security definer set search_path = '' as $$
  select h.checked_at, h.checked_at >= now() - interval '3 minutes'
  from public.workspace_members m left join public.recovery_heartbeat h on h.singleton
  where m.workspace_id = p_workspace_id and m.user_id = (select auth.uid());
$$;
revoke all on function public.get_recovery_health(uuid) from public, anon, authenticated;
grant execute on function public.get_recovery_health(uuid) to authenticated;

alter table public.workspaces add column seed_reference_date date;
-- Internal helper is callable only by the owner of the provisioning/reset functions.
create function public.seed_demo_history(p_workspace_id uuid, p_reference_date date) returns void
language plpgsql security definer set search_path = '' as $$
declare c1 uuid; c2 uuid; c3 uuid; p1 uuid; p2 uuid;
begin
  if p_reference_date is null or not exists(select 1 from public.workspaces w where w.id=p_workspace_id and w.mode='simulation') then
    raise exception 'invalid_seed_workspace';
  end if;
  insert into public.customers(workspace_id,external_customer_id,name,email)
    values(p_workspace_id,'demo_customer_01','Example Customer','customer@example.com') returning id into c1;
  insert into public.customers(workspace_id,external_customer_id,name,email)
    values(p_workspace_id,'demo_customer_02','Sample Studio','studio@example.com') returning id into c2;
  insert into public.customers(workspace_id,external_customer_id,name,email)
    values(p_workspace_id,'demo_customer_03','Demo Company','demo@example.com') returning id into c3;
  insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    values(p_workspace_id,c1,'simulation','seed_payment_01',25000,'USD','succeeded',((date_trunc('month',p_reference_date::timestamp)-interval '1 day')::timestamp at time zone 'Europe/Lisbon')) returning id into p1;
  insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    values(p_workspace_id,c2,'simulation','seed_payment_02',40000,'USD','succeeded',((date_trunc('month',p_reference_date::timestamp)-interval '2 months')::timestamp at time zone 'Europe/Lisbon')) returning id into p2;
  insert into public.payments(workspace_id,customer_id,source,external_payment_id,amount_minor,currency,status,occurred_at)
    values(p_workspace_id,c3,'simulation','seed_payment_03',12000,'USD','failed',(p_reference_date::timestamp at time zone 'Europe/Lisbon'));
  insert into public.refunds(workspace_id,payment_id,source,external_refund_id,amount_minor,occurred_at)
    values(p_workspace_id,p1,'simulation','seed_refund_01',5000,(date_trunc('month',p_reference_date::timestamp) at time zone 'Europe/Lisbon')),
          (p_workspace_id,p2,'simulation','seed_refund_02',10000,((date_trunc('month',p_reference_date::timestamp)-interval '1 month') at time zone 'Europe/Lisbon'));
end $$;
revoke all on function public.seed_demo_history(uuid,date) from public, anon, authenticated, service_role;

create or replace function public.provision_demo() returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_workspace uuid; v_reference date := (clock_timestamp() at time zone 'Europe/Lisbon')::date;
begin
  if v_user is null then raise exception 'authentication_required'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 0));
  select w.id into v_workspace from public.workspaces w join public.workspace_members m on m.workspace_id=w.id
    where m.user_id=v_user and m.role='owner' and w.mode='simulation' and (w.expires_at is null or w.expires_at>now())
    order by w.created_at,w.id limit 1;
  if v_workspace is not null then return v_workspace; end if;
  insert into public.workspaces(name,mode,seed_reference_date) values('Demo workspace','simulation',v_reference) returning id into v_workspace;
  insert into public.workspace_members(workspace_id,user_id,role) values(v_workspace,v_user,'owner');
  perform public.seed_demo_history(v_workspace,v_reference);
  return v_workspace;
end $$;

create or replace function public.reset_demo(p_workspace_id uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_generation bigint; v_reference date;
begin
  if v_user is null then raise exception 'authentication_required'; end if;
  select w.generation, coalesce(w.seed_reference_date,(clock_timestamp() at time zone 'Europe/Lisbon')::date)
    into v_generation,v_reference from public.workspaces w where w.id=p_workspace_id and w.mode='simulation' for update;
  if not found then raise exception 'workspace_not_found'; end if;
  if not exists(select 1 from public.workspace_members m where m.workspace_id=p_workspace_id and m.user_id=v_user and m.role='owner') then raise exception 'forbidden'; end if;
  delete from public.refunds r where r.workspace_id=p_workspace_id;
  delete from public.event_inbox e where e.workspace_id=p_workspace_id;
  delete from public.payments p where p.workspace_id=p_workspace_id;
  delete from public.customers c where c.workspace_id=p_workspace_id;
  update public.workspaces w set generation=w.generation+1, seed_reference_date=v_reference
    where w.id=p_workspace_id returning w.generation into v_generation;
  perform public.seed_demo_history(p_workspace_id,v_reference);
  return v_generation;
end $$;
