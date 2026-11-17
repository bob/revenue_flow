-- RevenueFlow: initial workspace and customer schema.
-- All example/demo data is added separately; this migration contains no seed data.

-- A workspace is the isolation boundary for a visitor or an owner test session.
create table public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) > 0),
  mode text not null default 'simulation'
    check (mode in ('simulation', 'stripe_test')),
  currency text not null default 'USD' check (currency = 'USD'),
  timezone text not null default 'Europe/Lisbon'
    check (length(btrim(timezone)) > 0),
  generation bigint not null default 1 check (generation >= 1),
  expires_at timestamptz,
  created_at timestamptz not null default now()
);

-- Membership is managed by trusted server-side provisioning, not visitors.
create table public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  created_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);

-- The primary key supports lookup by workspace; this index supports lookup by user.
create index workspace_members_user_workspace_idx
  on public.workspace_members (user_id, workspace_id);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  external_customer_id text not null
    check (length(btrim(external_customer_id)) > 0),
  name text not null check (length(btrim(name)) > 0),
  email text,
  created_at timestamptz not null default now(),
  constraint customers_workspace_external_id_key
    unique (workspace_id, external_customer_id),
  -- Later tenant-owned tables can reference (workspace_id, customer_id),
  -- ensuring a customer cannot be linked across workspaces.
  constraint customers_workspace_id_id_key unique (workspace_id, id)
);

create index customers_workspace_created_at_idx
  on public.customers (workspace_id, created_at desc);

-- RLS limits authenticated reads to a user's own workspace memberships.
-- The membership policy checks only user_id, so the workspace and customer
-- policies can query memberships without causing recursive RLS evaluation.
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.customers enable row level security;

-- New tables may receive default privileges on Supabase. Explicitly remove
-- browser-role access first, then grant only the reads required at this stage.
revoke all privileges on table public.workspaces from public, anon, authenticated;
revoke all privileges on table public.workspace_members from public, anon, authenticated;
revoke all privileges on table public.customers from public, anon, authenticated;

grant select on table public.workspaces to authenticated;
grant select on table public.workspace_members to authenticated;
grant select on table public.customers to authenticated;

-- Supabase's server-side service role may perform trusted administrative work.
-- Server routes using it must still verify the caller's authorization.
grant all privileges on table public.workspaces to service_role;
grant all privileges on table public.workspace_members to service_role;
grant all privileges on table public.customers to service_role;

create policy workspace_members_read_own
  on public.workspace_members
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy workspaces_read_as_member
  on public.workspaces
  for select to authenticated
  using (
    exists (
      select 1
      from public.workspace_members as member
      where member.workspace_id = workspaces.id
        and member.user_id = (select auth.uid())
    )
  );

create policy customers_read_as_member
  on public.customers
  for select to authenticated
  using (
    exists (
      select 1
      from public.workspace_members as member
      where member.workspace_id = customers.workspace_id
        and member.user_id = (select auth.uid())
    )
  );

-- No authenticated INSERT, UPDATE or DELETE policies are created here.
-- Provisioning and financial write paths will be introduced in later migrations.
