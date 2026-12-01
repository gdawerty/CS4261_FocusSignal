-- Run after migrations 001 and 002, before releasing the A/B assignment app/API.
-- Existing study_participants retain their pseudonymous codes but start unassigned.
-- Existing study_sessions are marked legacy and their condition values are not rewritten.
begin;

alter table public.study_participants
  add column if not exists experiment_condition text,
  add column if not exists enrolled_at timestamptz;
alter table public.study_participants
  drop constraint if exists study_participants_experiment_condition_check;
alter table public.study_participants
  add constraint study_participants_experiment_condition_check
  check (experiment_condition is null or experiment_condition in ('everyOpen','behaviorTriggered'));

alter table public.study_sessions
  add column if not exists participant_code text,
  add column if not exists assignment_type text not null default 'legacy';
alter table public.study_sessions
  drop constraint if exists study_sessions_assignment_type_check;
alter table public.study_sessions
  add constraint study_sessions_assignment_type_check
  check (assignment_type in ('legacy','enrollment'));
update public.study_sessions
set participant_code = nullif(session_data->>'participantCode','')
where participant_code is null;

alter table public.study_participants enable row level security;
revoke all on public.study_participants from public, anon, authenticated;
grant select, insert on public.study_participants to service_role;
alter table public.study_sessions enable row level security;
revoke all on public.study_sessions from public, anon, authenticated;
grant all on public.study_sessions to service_role;

-- A participant may transition from unassigned to assigned once; the code, account,
-- assigned condition, and enrollment timestamp cannot subsequently be changed.
create or replace function public.protect_study_participant_assignment()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.owner_id is distinct from old.owner_id
     or new.participant_code is distinct from old.participant_code
     or new.created_at is distinct from old.created_at then
    raise exception 'study participant identity is immutable';
  end if;
  if old.experiment_condition is not null
     and (new.experiment_condition is distinct from old.experiment_condition
          or new.enrolled_at is distinct from old.enrolled_at) then
    raise exception 'study participant assignment is immutable';
  end if;
  if (new.experiment_condition is null) <> (new.enrolled_at is null) then
    raise exception 'condition and enrollment timestamp must be set together';
  end if;
  return new;
end $$;
drop trigger if exists study_participant_assignment_immutable on public.study_participants;
create trigger study_participant_assignment_immutable
before update on public.study_participants
for each row execute function public.protect_study_participant_assignment();
revoke all on function public.protect_study_participant_assignment() from public, anon, authenticated;

-- Serialize all new allocations. Assign whichever arm currently has fewer enrolled
-- participants; randomize ties so the first assignment does not always favor one arm.
-- The global transaction lock keeps simultaneous requests from observing stale counts.
create or replace function public.study_participant_enrollment(p_owner uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  profile public.study_participants;
  every_count bigint;
  behavior_count bigint;
  assigned text;
begin
  perform pg_advisory_xact_lock(42610021);
  insert into public.study_participants(owner_id) values (p_owner)
    on conflict (owner_id) do nothing;
  select * into strict profile from public.study_participants
    where owner_id = p_owner for update;

  if profile.experiment_condition is null then
    select count(*) filter (where experiment_condition = 'everyOpen'),
           count(*) filter (where experiment_condition = 'behaviorTriggered')
      into every_count, behavior_count
      from public.study_participants
      where experiment_condition is not null;
    assigned := case
      when every_count = behavior_count then
        case when random() < 0.5 then 'everyOpen' else 'behaviorTriggered' end
      when every_count < behavior_count then 'everyOpen'
      else 'behaviorTriggered'
    end;
    update public.study_participants
      set experiment_condition = assigned, enrolled_at = now()
      where owner_id = p_owner
      returning * into profile;
  end if;

  return jsonb_build_object(
    'participant_code', profile.participant_code,
    'experiment_condition', profile.experiment_condition,
    'enrolled_at', profile.enrolled_at
  );
end $$;
revoke all on function public.study_participant_enrollment(uuid) from public, anon, authenticated;
grant execute on function public.study_participant_enrollment(uuid) to service_role;

-- Keep the earlier RPC available for already-installed app versions. It now returns
-- the same stable code while making the account's assignment available as well.
create or replace function public.study_participant_code(p_owner uuid)
returns text language sql security definer set search_path = public as $$
  select (public.study_participant_enrollment(p_owner)->>'participant_code')
$$;
revoke all on function public.study_participant_code(uuid) from public, anon, authenticated;
grant execute on function public.study_participant_code(uuid) to service_role;

-- The API's authenticated owner is the only identity input. New/controlled rows get
-- their code and condition from the enrollment table; legacy rows retain their
-- original condition and assignment class on later revisions.
create or replace function public.save_study_session(p_id uuid, p_owner uuid, p_revision integer,
 p_consent_version text, p_consent_at timestamptz, p_data jsonb, p_observed_at timestamptz)
returns text language plpgsql security definer set search_path = public as $$
declare
  current_row public.study_sessions;
  profile jsonb;
  canonical_data jsonb := p_data;
  canonical_code text;
  condition text;
  classification text;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_id::text, 0));
  select * into current_row from public.study_sessions where id = p_id for update;

  if found then
    if current_row.owner_id <> p_owner then return 'forbidden'; end if;
    classification := current_row.assignment_type;
    if classification = 'legacy' then
      if current_row.session_data->>'experimentCondition'
          is distinct from p_data->>'experimentCondition' then
        return 'condition_mismatch';
      end if;
      canonical_code := coalesce(current_row.participant_code,
                                 current_row.session_data->>'participantCode');
      if canonical_code is not null then
        canonical_data := jsonb_set(p_data, '{participantCode}', to_jsonb(canonical_code), true);
      end if;
    else
      profile := public.study_participant_enrollment(p_owner);
      canonical_code := profile->>'participant_code';
      condition := profile->>'experiment_condition';
      if p_data->>'mode' is distinct from 'simulated'
         and p_data->>'experimentCondition' is distinct from condition then
        return 'condition_mismatch';
      end if;
      if current_row.session_data->>'experimentCondition'
          is distinct from p_data->>'experimentCondition' then
        return 'condition_mismatch';
      end if;
      canonical_data := jsonb_set(p_data, '{participantCode}', to_jsonb(canonical_code), true);
    end if;

    if p_revision = current_row.revision and canonical_data = current_row.session_data then
      return 'duplicate';
    end if;
    if p_revision <= current_row.revision or p_observed_at < current_row.observed_at then
      return 'conflict';
    end if;
    if current_row.session_data->>'status' <> 'active' and canonical_data->>'status' = 'active' then
      return 'conflict';
    end if;
    if current_row.session_data->>'startedAt' <> canonical_data->>'startedAt' then
      return 'conflict';
    end if;
    if exists(select 1 from jsonb_array_elements(current_row.session_data->'triggers') old
       where not exists(select 1 from jsonb_array_elements(canonical_data->'triggers') new where new->>'id'=old->>'id'))
       or exists(select 1 from jsonb_array_elements(current_row.session_data->'decisions') old
       where not exists(select 1 from jsonb_array_elements(canonical_data->'decisions') new where new->>'id'=old->>'id')) then
      return 'conflict';
    end if;
    update public.study_sessions set revision=p_revision, session_data=canonical_data,
      participant_code=coalesce(canonical_code,current_row.participant_code),
      observed_at=p_observed_at, updated_at=now()
      where id=p_id;
  else
    if p_data->>'mode' = 'simulated' then return 'development_only'; end if;
    profile := public.study_participant_enrollment(p_owner);
    canonical_code := profile->>'participant_code';
    condition := profile->>'experiment_condition';
    if p_data->>'mode' is distinct from 'simulated'
       and p_data->>'experimentCondition' is distinct from condition then
      return 'condition_mismatch';
    end if;
    canonical_data := jsonb_set(p_data, '{participantCode}', to_jsonb(canonical_code), true);
    insert into public.study_sessions(id, owner_id, revision, consent_version, consent_at,
      session_data, observed_at, updated_at, participant_code, assignment_type)
    values(p_id,p_owner,p_revision,p_consent_version,p_consent_at,
      canonical_data,p_observed_at,now(),canonical_code,'enrollment');
  end if;
  return 'saved';
end $$;
revoke all on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) from public, anon, authenticated;
grant execute on function public.save_study_session(uuid,uuid,integer,text,timestamptz,jsonb,timestamptz) to service_role;

commit;
