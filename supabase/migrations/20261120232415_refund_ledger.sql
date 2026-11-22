-- Lesson 06A: local ledger exercise. Integrate this operation into apply_event
-- before describing it as an automated refund workflow. Not ready for public use.
create table public.refunds (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  payment_id uuid not null,
  source text not null check (source = 'simulation'),
  external_refund_id text not null check (length(btrim(external_refund_id)) between 1 and 200),
  amount_minor bigint not null check (amount_minor between 1 and 1000000000000),
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (workspace_id, source, external_refund_id),
  foreign key (workspace_id, payment_id) references public.payments(workspace_id, id)
);
create index refunds_workspace_occurred_idx on public.refunds(workspace_id, occurred_at desc);
alter table public.refunds enable row level security;
revoke all on public.refunds from public, anon, authenticated;
grant select on public.refunds to authenticated;
grant all on public.refunds to service_role;
create policy refunds_read_as_member on public.refunds for select to authenticated
  using (exists (select 1 from public.workspace_members m
                 where m.workspace_id = refunds.workspace_id and m.user_id = (select auth.uid())));

-- Restricted server/worker function. The payment row lock serializes refunds
-- for the same payment. A future apply_event must call it in the SAME transaction
-- as the inbox status update; do not call it as a separate n8n node.
create function public.record_refund(
  p_workspace_id uuid, p_payment_id uuid, p_external_refund_id text,
  p_amount_minor bigint, p_occurred_at timestamptz
) returns table(refund_id uuid, disposition text)
language plpgsql security definer set search_path = '' as $$
declare
  v_payment public.payments%rowtype;
  v_existing public.refunds%rowtype;
  v_total numeric;
  v_id uuid;
begin
  if p_external_refund_id is null or length(btrim(p_external_refund_id)) not between 1 and 200
     or p_amount_minor is null or p_amount_minor not between 1 and 1000000000000
     or p_occurred_at is null then raise exception 'invalid_refund'; end if;
  select * into v_payment from public.payments p
    where p.id=p_payment_id and p.workspace_id=p_workspace_id and p.status='succeeded' for update;
  if not found then raise exception 'payment_not_found'; end if;
  select * into v_existing from public.refunds r where r.workspace_id=p_workspace_id
    and r.source='simulation' and r.external_refund_id=p_external_refund_id;
  if found then
    if v_existing.payment_id <> p_payment_id or v_existing.amount_minor <> p_amount_minor
       or v_existing.occurred_at <> p_occurred_at then raise exception 'refund_identity_conflict'; end if;
    return query select v_existing.id, 'duplicate'::text; return;
  end if;
  select coalesce(sum(r.amount_minor),0) into v_total from public.refunds r
    where r.workspace_id=p_workspace_id and r.payment_id=p_payment_id;
  if v_total + p_amount_minor > v_payment.amount_minor then raise exception 'over_refund'; end if;
  insert into public.refunds(workspace_id,payment_id,source,external_refund_id,amount_minor,occurred_at)
  values(p_workspace_id,p_payment_id,'simulation',p_external_refund_id,p_amount_minor,p_occurred_at)
  on conflict (workspace_id,source,external_refund_id) do nothing returning id into v_id;
  if v_id is null then
    select * into strict v_existing from public.refunds r where r.workspace_id=p_workspace_id
      and r.source='simulation' and r.external_refund_id=p_external_refund_id;
    if v_existing.payment_id <> p_payment_id or v_existing.amount_minor <> p_amount_minor
       or v_existing.occurred_at <> p_occurred_at then raise exception 'refund_identity_conflict'; end if;
    return query select v_existing.id, 'duplicate'::text; return;
  end if;
  return query select v_id, 'created'::text;
end $$;
revoke all on function public.record_refund(uuid,uuid,text,bigint,timestamptz) from public, anon, authenticated;
grant execute on function public.record_refund(uuid,uuid,text,bigint,timestamptz) to service_role;
