-- The return values are decimal strings, preserving precision through JSON.
-- SECURITY INVOKER applies the caller's RLS policies to both tables.
create function public.get_dashboard_totals(p_workspace_id uuid)
returns table(gross_minor text, refund_minor text, net_minor text, payment_count text)
language sql stable security invoker set search_path = '' as $$
  with p as (
    select coalesce(sum(amount_minor),0) as gross, count(*) as n
    from public.payments where workspace_id=p_workspace_id and status='succeeded'
  ), r as (
    select coalesce(sum(amount_minor),0) as total
    from public.refunds where workspace_id=p_workspace_id
  )
  select p.gross::text,r.total::text,(p.gross-r.total)::text,p.n::text from p cross join r;
$$;

create function public.get_monthly_totals(p_workspace_id uuid)
returns table(month_start date, gross_minor text, refund_minor text, net_minor text)
language sql stable security invoker set search_path = '' as $$
  with p as (
    select date_trunc('month',occurred_at at time zone 'Europe/Lisbon')::date as m,
           sum(amount_minor) as total
    from public.payments where workspace_id=p_workspace_id and status='succeeded' group by 1
  ), r as (
    select date_trunc('month',occurred_at at time zone 'Europe/Lisbon')::date as m,
           sum(amount_minor) as total
    from public.refunds where workspace_id=p_workspace_id group by 1
  )
  select coalesce(p.m,r.m),coalesce(p.total,0)::text,coalesce(r.total,0)::text,
         (coalesce(p.total,0)-coalesce(r.total,0))::text
  from p full join r on p.m=r.m order by 1;
$$;
revoke all on function public.get_dashboard_totals(uuid) from public, anon, authenticated;
revoke all on function public.get_monthly_totals(uuid) from public, anon, authenticated;
grant execute on function public.get_dashboard_totals(uuid) to authenticated, service_role;
grant execute on function public.get_monthly_totals(uuid) to authenticated, service_role;
