-- Optional integration check in Supabase SQL Editor AFTER migrations 001 and 002.
-- Creates temporary Auth rows inside a transaction; ROLLBACK leaves no test data.
begin;
insert into auth.users (id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'), ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2');
do $$
declare
 sid uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
 owner_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
 owner_b uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
 payload jsonb := '{"id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","mode":"simulated","status":"active","startedAt":"2026-11-27T12:00:00Z","scheduledEnd":"2026-11-27T12:30:00Z","triggers":[],"decisions":[]}';
 result text;
 code_a text;
 code_b text;
begin
 code_a := public.study_participant_code(owner_a);
 code_b := public.study_participant_code(owner_b);
 assert code_a = public.study_participant_code(owner_a), 'stable account code';
 assert code_a <> code_b, 'distinct account codes';
 assert code_a <> owner_a::text, 'code is not the Auth UUID';
 payload := jsonb_set(payload, '{participantCode}', to_jsonb('manual-code'::text));
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'saved', 'initial insert';
 assert (select session_data->>'participantCode' = code_a from public.study_sessions where id=sid), 'server code replaces manual input';
 payload := payload - 'participantCode';
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'duplicate', 'idempotent replay';
 result := public.save_study_session(sid,owner_b,2,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:02:00Z');
 assert result = 'forbidden', 'cross-owner write denied';
 result := public.save_study_session(sid,owner_a,2,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:02:00Z');
 assert result = 'saved', 'new revision';
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'conflict', 'stale write denied';
 assert (select count(*) = 1 from public.study_sessions where id=sid), 'no duplicates';
 assert not has_table_privilege('authenticated','public.study_participants','select'), 'no mapping disclosure';
 assert not has_function_privilege('authenticated','public.study_participant_code(uuid)','execute'), 'no arbitrary identity lookup';
 assert not has_table_privilege('anon','public.study_sessions','select'), 'no anonymous reads';
 assert not has_table_privilege('authenticated','public.study_sessions','insert'), 'no direct participant writes';
end $$;
rollback;
