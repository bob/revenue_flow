-- Qualify processing-attempt columns in the local Stripe worker.
create or replace function public.apply_event(p_event_id uuid,p_lease_token uuid)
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
  update public.processing_attempts as a set outcome='processed',finished_at=now()
    where a.event_id=e.id and a.lease_token=p_lease_token and a.outcome='started';
  return query select p.id,'processed'::text;
end $$;
revoke all on function public.apply_event(uuid,uuid) from public,anon,authenticated;
grant execute on function public.apply_event(uuid,uuid) to service_role;
