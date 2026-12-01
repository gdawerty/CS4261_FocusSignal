-- Run after 001_study_api.sql, before deploying the participant-code API.
-- Existing session revisions and events are preserved; manual labels are replaced.
begin;
create table if not exists public.study_participants (
 owner_id uuid primary key references auth.users(id),
 participant_code text not null unique default ('P-' || replace(gen_random_uuid()::text, '-', '')),
 created_at timestamptz not null default now()
);
alter table public.study_participants enable row level security;
revoke all on public.study_participants from public, anon, authenticated;
grant select, insert on public.study_participants to service_role;

create or replace function public.study_participant_code(p_owner uuid)
returns text language plpgsql security definer set search_path = public as $$
declare code text;
begin
 insert into public.study_participants(owner_id) values(p_owner)
 on conflict(owner_id) do nothing;
 select participant_code into strict code from public.study_participants where owner_id=p_owner;
 return code;
end $$;
revoke all on function public.study_participant_code(uuid) from public, anon, authenticated;
grant execute on function public.study_participant_code(uuid) to service_role;

-- Preserve original research labels privately for reconciling older exports/notes.
create table if not exists public.study_participant_legacy_codes (
 session_id uuid primary key references public.study_sessions(id) on delete cascade,
 participant_code text not null
);
alter table public.study_participant_legacy_codes enable row level security;
revoke all on public.study_participant_legacy_codes from public, anon, authenticated;
grant select on public.study_participant_legacy_codes to service_role;
insert into public.study_participant_legacy_codes(session_id, participant_code)
select s.id, s.session_data->>'participantCode' from public.study_sessions s
where s.session_data->>'participantCode' is not null
and not exists(select 1 from public.study_participants p
 where p.owner_id=s.owner_id and p.participant_code=s.session_data->>'participantCode')
on conflict(session_id) do nothing;

-- Assign one random, persistent code per existing account, including legacy labels.
insert into public.study_participants(owner_id)
select distinct owner_id from public.study_sessions on conflict(owner_id) do nothing;
update public.study_sessions s set session_data=jsonb_set(s.session_data, '{participantCode}', to_jsonb(p.participant_code))
from public.study_participants p where s.owner_id=p.owner_id;

create or replace function public.save_study_session(p_id uuid, p_owner uuid, p_revision integer,
 p_consent_version text, p_consent_at timestamptz, p_data jsonb, p_observed_at timestamptz)
returns text language plpgsql security definer set search_path = public as $$
declare current_row public.study_sessions;
begin
 p_data := jsonb_set(p_data, '{participantCode}', to_jsonb(public.study_participant_code(p_owner)));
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
   insert into public.study_sessions(id, owner_id, revision, consent_version, consent_at, session_data, observed_at, updated_at) values(p_id,p_owner,p_revision,p_consent_version,p_consent_at,p_data,p_observed_at,now());
 end if;
 return 'saved';
end $$;
revoke all on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) from public, anon, authenticated;
grant execute on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) to service_role;
commit;
