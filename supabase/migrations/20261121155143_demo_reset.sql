-- Lesson 06D: protect enqueue from racing with a simulation reset.
-- Apply after event_types.sql. All existing callers must pass the generation.
alter function public.enqueue_event(uuid,jsonb) rename to enqueue_event_unchecked_internal;
revoke all on function public.enqueue_event_unchecked_internal(uuid,jsonb) from public, anon, authenticated, service_role;

create function public.enqueue_event(p_workspace_id uuid,p_event jsonb,p_expected_generation bigint)
returns table(event_id uuid,disposition text)
language plpgsql security definer set search_path = '' as $$
declare v_generation bigint;
begin
  if p_expected_generation is null then raise exception 'expected_generation_required'; end if;
  -- Held through the insert: reset cannot change the generation mid-enqueue.
  select w.generation into v_generation from public.workspaces w
    where w.id=p_workspace_id and w.mode='simulation' for share;
  if not found then raise exception 'workspace_not_found'; end if;
  if v_generation <> p_expected_generation then raise exception 'stale_generation'; end if;
  return query select e.event_id,e.disposition
    from public.enqueue_event_unchecked_internal(p_workspace_id,p_event) e;
end $$;
revoke all on function public.enqueue_event(uuid,jsonb,bigint) from public, anon, authenticated;
grant execute on function public.enqueue_event(uuid,jsonb,bigint) to service_role;

-- This function deliberately deletes fictional simulation data, not real money data.
create function public.reset_demo(p_workspace_id uuid)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_user uuid:=auth.uid(); v_generation bigint;
begin
  if v_user is null then raise exception 'authentication_required'; end if;
  -- Lock the workspace first, matching apply_event/record_failure.
  select w.generation into v_generation from public.workspaces w
    where w.id=p_workspace_id and w.mode='simulation' for update;
  if not found then raise exception 'workspace_not_found'; end if;
  if not exists (select 1 from public.workspace_members m where m.workspace_id=p_workspace_id
                 and m.user_id=v_user and m.role='owner') then raise exception 'forbidden'; end if;
  delete from public.refunds r where r.workspace_id=p_workspace_id;
  delete from public.event_inbox e where e.workspace_id=p_workspace_id; -- cascades attempts
  delete from public.payments p where p.workspace_id=p_workspace_id;
  delete from public.customers c where c.workspace_id=p_workspace_id;
  update public.workspaces w set generation=w.generation+1 where w.id=p_workspace_id returning w.generation into v_generation;
  insert into public.customers(workspace_id,external_customer_id,name,email)
    values(p_workspace_id,'demo_customer_01','Example Customer','customer@example.com');
  return v_generation;
end $$;
revoke all on function public.reset_demo(uuid) from public, anon, authenticated;
grant execute on function public.reset_demo(uuid) to authenticated;
