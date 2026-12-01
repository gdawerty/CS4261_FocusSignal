-- Optional transactional integration check AFTER migrations 001, 002 and 003.
-- Run in the SQL Editor only if you want to validate DB behavior. Everything rolls back.
begin;
insert into auth.users (id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'), ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2')
on conflict (id) do nothing;
do $$
declare
  sid uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1';
  owner_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
  owner_b uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
  profile_a jsonb;
  profile_b jsonb;
  arm text;
  payload jsonb;
  result text;
begin
  profile_a := public.study_participant_enrollment(owner_a);
  profile_b := public.study_participant_enrollment(owner_b);
  assert profile_a = public.study_participant_enrollment(owner_a), 'same account keeps assignment';
  assert profile_a->>'participant_code' <> profile_b->>'participant_code', 'accounts have distinct participant IDs';
  assert profile_a->>'experiment_condition' in ('everyOpen','behaviorTriggered'), 'condition is one of the two arms';
  assert (profile_a->>'enrolled_at') is not null, 'enrollment timestamp returned';
  arm := profile_a->>'experiment_condition';

  payload := jsonb_build_object('id',sid,'participantCode','client-forgery','mode','shortcuts',
    'experimentCondition',case when arm='everyOpen' then 'behaviorTriggered' else 'everyOpen' end,
    'status','active','startedAt','2026-12-01T12:00:00Z','scheduledEnd','2026-12-01T12:30:00Z',
    'triggers','[]'::jsonb,'decisions','[]'::jsonb);
  result := public.save_study_session(sid,owner_a,1,'study-v1','2026-12-01T12:00:00Z',payload,'2026-12-01T12:00:01Z');
  assert result='condition_mismatch', 'wrong assigned condition is rejected';

  payload := jsonb_set(payload,'{experimentCondition}',to_jsonb(arm));
  result := public.save_study_session(sid,owner_a,1,'study-v1','2026-12-01T12:00:00Z',payload,'2026-12-01T12:00:01Z');
  assert result='saved', 'correctly assigned condition saves';
  assert (select participant_code=profile_a->>'participant_code'
          and session_data->>'participantCode'=profile_a->>'participant_code'
          and assignment_type='enrollment'
          from public.study_sessions where id=sid), 'DB replaces client identity and labels controlled data';

  result := public.save_study_session(sid,owner_b,2,'study-v1','2026-12-01T12:00:00Z',payload,'2026-12-01T12:00:02Z');
  assert result='forbidden', 'another account cannot revise the session';
  payload := jsonb_set(payload,'{experimentCondition}',to_jsonb(case when arm='everyOpen' then 'behaviorTriggered' else 'everyOpen' end));
  result := public.save_study_session(sid,owner_a,2,'study-v1','2026-12-01T12:00:00Z',payload,'2026-12-01T12:00:02Z');
  assert result='condition_mismatch', 'revision cannot switch experiment condition';
  assert not has_table_privilege('anon','public.study_sessions','select'), 'anon cannot read study rows directly';
  assert not has_table_privilege('authenticated','public.study_sessions','insert'), 'users cannot insert directly';
  assert not has_function_privilege('authenticated','public.study_participant_enrollment(uuid)','execute'),
    'participants cannot call the owner-parameterized RPC directly';
end $$;
rollback;
