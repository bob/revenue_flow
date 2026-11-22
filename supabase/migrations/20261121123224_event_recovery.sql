-- Lesson 06B: add retries and expired-lease recovery to lesson 03.
alter table public.event_inbox drop constraint event_inbox_status_check;
alter table public.event_inbox add constraint event_inbox_status_check
  check (status in ('pending','processing','processed','retry_wait','dead'));
alter table public.event_inbox add column next_attempt_at timestamptz;
alter table public.event_inbox add column last_error_code text;
create index event_inbox_retry_idx on public.event_inbox(next_attempt_at) where status='retry_wait';
create index event_inbox_lease_idx on public.event_inbox(lease_expires_at) where status='processing';
alter table public.processing_attempts drop constraint processing_attempts_outcome_check;
alter table public.processing_attempts add constraint processing_attempts_outcome_check
  check (outcome in ('started','processed','failed','expired'));

create or replace function public.claim_events(p_limit integer default 1)
returns table(event_id uuid, lease_token uuid)
language plpgsql security definer set search_path = '' as $$
declare v_event public.event_inbox%rowtype; v_token uuid;
begin
  if p_limit is null or p_limit not between 1 and 25 then raise exception 'invalid_batch_size'; end if;
  for v_event in
    select e.* from public.event_inbox e
    where e.status='pending' or (e.status='retry_wait' and e.next_attempt_at <= clock_timestamp())
      or (e.status='processing' and e.lease_expires_at <= clock_timestamp())
    order by e.received_at,e.id for update skip locked limit p_limit
  loop
    if v_event.status='processing' then
      update public.processing_attempts a set outcome='expired', finished_at=now()
        where a.event_id=v_event.id and a.lease_token=v_event.lease_token and a.outcome='started';
    end if;
    if v_event.attempt_count >= 5 then
      update public.event_inbox e set status='dead',lease_token=null,lease_expires_at=null,
        next_attempt_at=null,last_error_code='ATTEMPTS_EXHAUSTED' where e.id=v_event.id;
      continue;
    end if;
    v_token := gen_random_uuid();
    update public.event_inbox e set status='processing', lease_token=v_token,
      lease_expires_at=clock_timestamp()+interval '5 minutes', next_attempt_at=null,
      attempt_count=e.attempt_count+1 where e.id=v_event.id;
    insert into public.processing_attempts(workspace_id,event_id,attempt_number,lease_token)
      values(v_event.workspace_id,v_event.id,v_event.attempt_count+1,v_token);
    event_id:=v_event.id; lease_token:=v_token; return next;
  end loop;
end $$;

create function public.record_failure(p_event_id uuid,p_lease_token uuid,p_code text,p_class text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_workspace uuid; v_generation bigint; v_event public.event_inbox%rowtype; v_status text; v_delay interval;
begin
  if p_code is null or p_code !~ '^[A-Z0-9_]{1,60}$' or p_class not in ('transient','dependency','permanent') or p_class is null then
    raise exception 'invalid_failure_classification';
  end if;
  select e.workspace_id into v_workspace from public.event_inbox e where e.id=p_event_id;
  if not found then raise exception 'event_not_found'; end if;
  select w.generation into v_generation from public.workspaces w where w.id=v_workspace for update;
  select * into v_event from public.event_inbox e where e.id=p_event_id for update;
  if not found or v_event.generation <> v_generation or v_event.status <> 'processing'
     or v_event.lease_token is distinct from p_lease_token or v_event.lease_expires_at <= clock_timestamp() then
    raise exception 'invalid_or_expired_lease';
  end if;
  v_status := case when p_class='permanent' or v_event.attempt_count >= 5 then 'dead' else 'retry_wait' end;
  v_delay := case v_event.attempt_count when 1 then interval '10 seconds' when 2 then interval '30 seconds'
    when 3 then interval '2 minutes' else interval '5 minutes' end;
  update public.event_inbox e set status=v_status, lease_token=null, lease_expires_at=null,
    next_attempt_at=case when v_status='retry_wait' then clock_timestamp()+v_delay else null end,
    last_error_code=p_code where e.id=v_event.id;
  update public.processing_attempts a set outcome='failed',finished_at=now()
    where a.event_id=v_event.id and a.lease_token=p_lease_token and a.outcome='started';
  return v_status;
end $$;
revoke all on function public.record_failure(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.record_failure(uuid,uuid,text,text) to service_role;
