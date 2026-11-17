with new_workspace as (
  insert into public.workspaces (name)
  values ('Demo workspace B')
  returning id
), new_membership as (
  insert into public.workspace_members (workspace_id, user_id, role)
  select id, 'd9a8c44c-145f-4553-9b2b-1dde74ee5bbc'::uuid, 'owner'
  from new_workspace
  returning workspace_id
), new_customer as (
  insert into public.customers (workspace_id, external_customer_id, name, email)
  select workspace_id, 'demo-customer-b', 'Example Customer B', 'b@example.com'
  from new_membership
  returning id
)
select workspace_id from new_membership;