-- Optional integration check in Supabase SQL Editor AFTER migration 001.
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
begin
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'saved', 'initial insert';
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'duplicate', 'idempotent replay';
 result := public.save_study_session(sid,owner_b,2,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:02:00Z');
 assert result = 'forbidden', 'cross-owner write denied';
 result := public.save_study_session(sid,owner_a,2,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:02:00Z');
 assert result = 'saved', 'new revision';
 result := public.save_study_session(sid,owner_a,1,'study-v1','2026-11-27T12:00:00Z',payload,'2026-11-27T12:01:00Z');
 assert result = 'conflict', 'stale write denied';
 assert (select count(*) = 1 from public.study_sessions where id=sid), 'no duplicates';
 assert not has_table_privilege('anon','public.study_sessions','select'), 'no anonymous reads';
 assert not has_table_privilege('authenticated','public.study_sessions','insert'), 'no direct participant writes';
end $$;
rollback;
