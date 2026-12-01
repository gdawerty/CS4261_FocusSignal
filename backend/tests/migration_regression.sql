-- DISPOSABLE DATABASE ONLY. Run with psql -v ON_ERROR_STOP=1 -f this_file.
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create table auth.users(id uuid primary key);
\ir ../migrations/001_study_api.sql
insert into auth.users values
 ('11111111-1111-4111-8111-111111111111'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2');

-- A pre-enrollment record with a real historical arm must not be re-labelled.
select public.save_study_session(
 '22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111', 4,
 'study-v1', '2026-11-27T12:00:00Z',
 '{"participantCode":"P01","mode":"shortcuts","experimentCondition":"behaviorTriggered","status":"completed","startedAt":"2026-11-27T12:00:00Z","endedAt":"2026-11-27T12:20:00Z","triggers":[{"id":"trigger-1"}],"decisions":[{"id":"decision-1"}],"ratings":{"usefulness":4,"annoyance":2}}',
 '2026-11-27T12:20:00Z');
create temp table before_migration as select * from public.study_sessions;
\ir ../migrations/002_participant_codes.sql
create temp table codes_before_rerun as select * from public.study_participants;
\ir ../migrations/002_participant_codes.sql
\ir ../migrations/003_experiment_assignment.sql
create temp table participants_before_rerun as select * from public.study_participants;
\ir ../migrations/003_experiment_assignment.sql

do $$
declare
  old_row public.study_sessions;
  result text;
  old_code text;
  enrollment_a jsonb;
  enrollment_b jsonb;
  enrollment_again jsonb;
  assigned text;
  assignment_change_rejected boolean := false;
  new_session_id uuid := 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';
  new_payload jsonb;
begin
  assert not exists(
    select 1 from before_migration b join public.study_sessions s using(id)
    where (to_jsonb(b)-'session_data') <>
          (to_jsonb(s)-'session_data'-'participant_code'-'assignment_type')
       or (b.session_data-'participantCode') <> (s.session_data-'participantCode')
  ), 'migrations preserve historical session fields and event data';
  assert not exists((select owner_id,participant_code,created_at from codes_before_rerun
                     except select owner_id,participant_code,created_at from public.study_participants)
    union all (select owner_id,participant_code,created_at from public.study_participants
               except select owner_id,participant_code,created_at from codes_before_rerun)),
    'rerunning migration 002 preserves participant codes';
  assert not exists((select owner_id,participant_code,created_at,experiment_condition,enrolled_at from participants_before_rerun
                     except select owner_id,participant_code,created_at,experiment_condition,enrolled_at from public.study_participants)
    union all (select owner_id,participant_code,created_at,experiment_condition,enrolled_at from public.study_participants
               except select owner_id,participant_code,created_at,experiment_condition,enrolled_at from participants_before_rerun)),
    'rerunning migration 003 preserves participant assignments';
  assert (select participant_code='P01' from public.study_participant_legacy_codes
    where session_id='22222222-2222-4222-8222-222222222222'), 'original participant label retained privately';
  assert not has_table_privilege('authenticated','public.study_participant_legacy_codes','select'), 'legacy labels private';

  select s.* into strict old_row from public.study_sessions s
    where id='22222222-2222-4222-8222-222222222222';
  assert old_row.assignment_type='legacy', 'existing records stay outside the controlled experiment';
  assert old_row.session_data->>'experimentCondition'='behaviorTriggered', 'historical condition is unchanged';
  old_code := old_row.session_data->>'participantCode';
  result := public.save_study_session(old_row.id,old_row.owner_id,old_row.revision,old_row.consent_version,
    old_row.consent_at,old_row.session_data,old_row.observed_at);
  assert result='duplicate', 'legacy client retry remains idempotent';
  result := public.save_study_session(old_row.id,old_row.owner_id,5,old_row.consent_version,
    old_row.consent_at,jsonb_set(old_row.session_data,'{ratings,usefulness}','5')-'participantCode',
    old_row.observed_at + interval '1 second');
  assert result='saved', 'legacy session can receive a later revision';
  assert (select assignment_type='legacy' and session_data->>'experimentCondition'='behaviorTriggered'
          and session_data->>'participantCode'=old_code from public.study_sessions where id=old_row.id),
    'legacy update retains its class, original condition, and pseudonym';
  result := public.save_study_session(old_row.id,old_row.owner_id,6,old_row.consent_version,
    old_row.consent_at,jsonb_set(old_row.session_data,'{experimentCondition}','"everyOpen"'),
    old_row.observed_at + interval '2 seconds');
  assert result='condition_mismatch', 'legacy revision cannot change experiment condition';

  enrollment_a := public.study_participant_enrollment('11111111-1111-4111-8111-111111111111');
  enrollment_again := public.study_participant_enrollment('11111111-1111-4111-8111-111111111111');
  enrollment_b := public.study_participant_enrollment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2');
  assert enrollment_a=enrollment_again, 'repeated enrollment returns identical persisted data';
  assert enrollment_a->>'participant_code' <> enrollment_b->>'participant_code', 'accounts have distinct pseudonyms';
  assert (select count(*) filter(where experiment_condition='everyOpen') =
                 count(*) filter(where experiment_condition='behaviorTriggered')
          from public.study_participants where experiment_condition is not null),
    'serialized allocation is balanced after two new enrollments';
  assert position('pg_advisory_xact_lock(42610021)' in
    pg_get_functiondef('public.study_participant_enrollment(uuid)'::regprocedure)) > 0,
    'allocation uses a transaction-scoped global lock for concurrent enrollments';
  assigned := enrollment_a->>'experiment_condition';
  assert (select experiment_condition=assigned and enrolled_at is not null
          from public.study_participants where owner_id='11111111-1111-4111-8111-111111111111'),
    'condition and enrollment time persist on participant';
  begin
    update public.study_participants
      set experiment_condition=case when assigned='everyOpen' then 'behaviorTriggered' else 'everyOpen' end
      where owner_id='11111111-1111-4111-8111-111111111111';
  exception when raise_exception then
    assignment_change_rejected := true;
  end;
  assert assignment_change_rejected, 'participant assignment cannot be changed after enrollment';

  new_payload := jsonb_build_object('participantCode','forged-code','mode','shortcuts',
    'experimentCondition',case when assigned='everyOpen' then 'behaviorTriggered' else 'everyOpen' end,
    'status','active','startedAt','2026-12-01T12:00:00Z','scheduledEnd','2026-12-01T12:30:00Z',
    'triggers','[]'::jsonb,'decisions','[]'::jsonb);
  result := public.save_study_session(new_session_id,'11111111-1111-4111-8111-111111111111',1,
    'study-v1','2026-12-01T12:00:00Z',new_payload,'2026-12-01T12:00:01Z');
  assert result='condition_mismatch', 'wrong A/B arm is rejected';
  new_payload := jsonb_set(new_payload,'{experimentCondition}',to_jsonb(assigned));
  result := public.save_study_session(new_session_id,'11111111-1111-4111-8111-111111111111',1,
    'study-v1','2026-12-01T12:00:00Z',new_payload,'2026-12-01T12:00:01Z');
  assert result='saved', 'valid assigned-condition session is accepted';
  assert (select assignment_type='enrollment'
          and participant_code=enrollment_a->>'participant_code'
          and session_data->>'participantCode'=enrollment_a->>'participant_code'
          and session_data->>'experimentCondition'=assigned
          from public.study_sessions where id=new_session_id),
    'new study row is stamped from server-side enrollment';
  result := public.save_study_session(new_session_id,'11111111-1111-4111-8111-111111111111',2,
    'study-v1','2026-12-01T12:00:00Z',
    jsonb_set(new_payload,'{experimentCondition}',to_jsonb(case when assigned='everyOpen' then 'behaviorTriggered' else 'everyOpen' end)),
    '2026-12-01T12:00:02Z');
  assert result='condition_mismatch', 'enrolled session revision cannot switch arms';

  result := public.save_study_session('dddddddd-dddd-4ddd-8ddd-ddddddddddd1',
    '11111111-1111-4111-8111-111111111111',1,'study-v1','2026-12-01T12:00:00Z',
    jsonb_build_object('mode','simulated','status','active','experimentCondition',assigned),
    '2026-12-01T12:00:01Z');
  assert result='development_only', 'simulated sessions are kept out of study records';
  assert not has_table_privilege('anon','public.study_sessions','select'), 'anonymous reads denied';
  assert not has_table_privilege('authenticated','public.study_sessions','insert'), 'direct participant inserts denied';
  assert not has_function_privilege('authenticated','public.study_participant_enrollment(uuid)','execute'),
    'enrollment RPC is not directly callable by participants';
end $$;
