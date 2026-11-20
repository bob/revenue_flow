-- Lesson 05 local-only provisioning. Add persistent rate limits before public use.
create function public.provision_demo()
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_workspace uuid;
begin
  if v_user is null then raise exception 'authentication_required'; end if;
  -- Serialize concurrent starts for the same user within this transaction.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 0));
  select w.id into v_workspace from public.workspaces w
    join public.workspace_members m on m.workspace_id = w.id
    where m.user_id = v_user and m.role = 'owner' and w.mode = 'simulation'
      and (w.expires_at is null or w.expires_at > now())
    order by w.created_at, w.id limit 1;
  if v_workspace is not null then return v_workspace; end if;
  insert into public.workspaces(name, mode) values ('Demo workspace', 'simulation') returning id into v_workspace;
  insert into public.workspace_members(workspace_id, user_id, role) values (v_workspace,v_user,'owner');
  insert into public.customers(workspace_id, external_customer_id, name, email)
    values (v_workspace,'demo_customer_01','Example Customer','customer@example.com');
  return v_workspace;
end $$;
revoke all on function public.provision_demo() from public, anon, authenticated;
grant execute on function public.provision_demo() to authenticated;
