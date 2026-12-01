-- DISPOSABLE DATABASE ONLY. Run with psql -v ON_ERROR_STOP=1 -f this_file.
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create table auth.users(id uuid primary key);
\ir ../migrations/001_study_api.sql
insert into auth.users values ('11111111-1111-4111-8111-111111111111');
select public.save_study_session(
 '22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111', 4,
 'study-v1', '2026-11-27T12:00:00Z',
 '{"participantCode":"P01","status":"completed","startedAt":"2026-11-27T12:00:00Z","endedAt":"2026-11-27T12:20:00Z","triggers":[{"id":"trigger-1"}],"decisions":[{"id":"decision-1"}],"ratings":{"usefulness":4,"annoyance":2}}',
 '2026-11-27T12:20:00Z');
create temp table before_migration as select * from public.study_sessions;
\ir ../migrations/002_participant_codes.sql
create temp table codes_before_rerun as select * from public.study_participants;
\ir ../migrations/002_participant_codes.sql
-- A new optional column must not break session inserts in future migrations.
alter table public.study_sessions add column future_optional text;
do $$
declare old_row public.study_sessions; result text;
begin
 assert not exists(select 1 from before_migration b join public.study_sessions s using(id)
   where (to_jsonb(b)-'session_data') <> (to_jsonb(s)-'session_data'-'future_optional')
   or (b.session_data-'participantCode') <> (s.session_data-'participantCode')), 'migration preserves all non-code data';
 assert not exists((select * from codes_before_rerun except select * from public.study_participants)
   union all (select * from public.study_participants except select * from codes_before_rerun)), 'rerun preserves codes';
 assert (select participant_code='P01' from public.study_participant_legacy_codes
   where session_id='22222222-2222-4222-8222-222222222222'), 'original label retained after rerun';
 assert not has_table_privilege('authenticated','public.study_participant_legacy_codes','select'), 'legacy labels private';
 select s.* into old_row from public.study_sessions s where id='22222222-2222-4222-8222-222222222222';
 result := public.save_study_session(old_row.id,old_row.owner_id,old_row.revision,old_row.consent_version,
   old_row.consent_at,jsonb_set(old_row.session_data,'{participantCode}','"P01"'),old_row.observed_at);
 assert result='duplicate', 'old client retry after migration remains idempotent';
 result := public.save_study_session(old_row.id,old_row.owner_id,5,old_row.consent_version,
   old_row.consent_at,jsonb_set(old_row.session_data,'{ratings,usefulness}','5')-'participantCode',old_row.observed_at);
 assert result='saved', 'older client can update without sending code';
 assert (select session_data->>'participantCode'=public.study_participant_code(old_row.owner_id)
   from public.study_sessions where id=old_row.id), 'update retains canonical code';
end $$;
\ir database_smoke.sql
