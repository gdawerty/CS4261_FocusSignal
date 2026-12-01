-- OPTIONAL AND DESTRUCTIVE: removes FocusSignal study sessions, legacy-label
-- mappings, participant pseudonyms, and A/B assignments from this Supabase project.
-- It does NOT delete auth.users, administrator allowlists, Auth permissions, or
-- unrelated tables. Do not run this unless the study team explicitly intends a reset.
begin;
delete from public.study_sessions;
delete from public.study_participant_legacy_codes;
delete from public.study_participants;
commit;
