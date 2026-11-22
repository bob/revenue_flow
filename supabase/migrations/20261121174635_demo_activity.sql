-- Public RPC returns only explicitly selected fields for the caller's workspace.
create function public.get_demo_activity(p_workspace_id uuid)
returns table(event_id uuid, status text, received_at timestamptz, attempt_count integer)
language sql stable security definer set search_path = '' as $$
  select e.id,e.status,e.received_at,e.attempt_count from public.event_inbox e
  where e.workspace_id = p_workspace_id
    and exists(select 1 from public.workspace_members m
               where m.workspace_id=p_workspace_id and m.user_id=(select auth.uid()))
  order by e.received_at desc,e.id desc limit 50;
$$;
revoke all on function public.get_demo_activity(uuid) from public, anon, authenticated;
grant execute on function public.get_demo_activity(uuid) to authenticated;
