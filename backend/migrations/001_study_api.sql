-- Run once in Supabase SQL Editor. Existing focus_sessions records are preserved.
begin;
create table if not exists public.study_sessions (
 id uuid primary key,
 owner_id uuid not null references auth.users(id),
 revision integer not null check (revision > 0),
 consent_version text not null,
 consent_at timestamptz not null,
 session_data jsonb not null,
 observed_at timestamptz not null,
 updated_at timestamptz not null default now()
);
alter table public.study_sessions enable row level security;
revoke all on public.study_sessions from anon, authenticated;
grant all on public.study_sessions to service_role;
create index if not exists study_sessions_owner on public.study_sessions(owner_id, id);

-- Atomic compare-and-swap: retries are idempotent; stale or competing writes cannot overwrite.
create or replace function public.save_study_session(p_id uuid, p_owner uuid, p_revision integer,
 p_consent_version text, p_consent_at timestamptz, p_data jsonb, p_observed_at timestamptz)
returns text language plpgsql security definer set search_path = public as $$
declare current_row public.study_sessions;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_id::text, 0));
 select * into current_row from public.study_sessions where id = p_id for update;
 if found then
   if current_row.owner_id <> p_owner then return 'forbidden'; end if;
   if p_revision = current_row.revision and p_data = current_row.session_data then return 'duplicate'; end if;
   if p_revision <= current_row.revision or p_observed_at < current_row.observed_at then return 'conflict'; end if;
   if current_row.session_data->>'status' <> 'active' and p_data->>'status' = 'active' then return 'conflict'; end if;
   if current_row.session_data->>'startedAt' <> p_data->>'startedAt' then return 'conflict'; end if;
   -- Existing events must survive each snapshot; intent/reopen fields may be updated.
   if exists(select 1 from jsonb_array_elements(current_row.session_data->'triggers') old
      where not exists(select 1 from jsonb_array_elements(p_data->'triggers') new where new->>'id'=old->>'id'))
      or exists(select 1 from jsonb_array_elements(current_row.session_data->'decisions') old
      where not exists(select 1 from jsonb_array_elements(p_data->'decisions') new where new->>'id'=old->>'id'))
      then return 'conflict'; end if;
   update public.study_sessions set revision=p_revision, session_data=p_data,
     observed_at=p_observed_at, updated_at=now() where id=p_id;
 else
   insert into public.study_sessions values(p_id,p_owner,p_revision,p_consent_version,p_consent_at,p_data,p_observed_at,now());
 end if;
 return 'saved';
end $$;
revoke all on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) from public, anon, authenticated;
grant execute on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) to service_role;
commit;
-- After all test phones install the new app, revoke old direct data access too:
-- revoke all on public.focus_sessions from anon, authenticated;
