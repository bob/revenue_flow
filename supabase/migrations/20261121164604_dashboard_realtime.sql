-- Apply to the local project first. RLS must already protect these tables.
do $$ begin
  if not exists (select 1 from pg_catalog.pg_publication_tables
                 where pubname='supabase_realtime' and schemaname='public' and tablename='payments') then
    alter publication supabase_realtime add table public.payments;
  end if;
  if not exists (select 1 from pg_catalog.pg_publication_tables
                 where pubname='supabase_realtime' and schemaname='public' and tablename='refunds') then
    alter publication supabase_realtime add table public.refunds;
  end if;
end $$;
