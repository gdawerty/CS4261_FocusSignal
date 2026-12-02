# FocusSignal authenticated Azure backend

Architecture: iPhone -> Azure study API -> Supabase database; dashboard -> Azure study API.
Both clients sign in through Supabase Auth. Only authentication calls go directly to
Supabase. Azure validates each bearer token against Supabase `/auth/v1/user` and never
trusts a client-supplied owner ID. Dashboard access additionally requires an explicit
server-side user UUID allowlist. No shared dashboard token is used anymore.

## Cloud rollout (in this order)

1. In Supabase SQL Editor run `migrations/001_study_api.sql`. This creates a separate
   `study_sessions` table and an atomic save RPC, with no anon/authenticated table or
   RPC access. Old `focus_sessions` data remains untouched and is not silently assigned
   to new user accounts or mixed into the study dashboard.
2. Enable email/password authentication in Supabase Authentication. Create the study
   team accounts (or sign up in the app) and complete email confirmation if enabled.
   Copy team members' user UUIDs from Authentication -> Users. Organization membership
   is NOT an application login and does not grant dashboard access.
3. On Azure Web App `focussignal-api` set:
   - `SUPABASE_URL=https://ynhkcmohkvktbdbvptaf.supabase.co`
   - `SUPABASE_SERVER_KEY`: legacy service_role JWT, server only.
   - `SUPABASE_PUBLISHABLE_KEY`: project's public publishable key (same project as iOS).
   - `ADMIN_USER_IDS`: comma-separated confirmed Auth user UUIDs for the team.
   - `DASHBOARD_ORIGIN`: only needed if Aaron hosts a separate dashboard; exact HTTPS
     origin without trailing slash. The included dashboard is served by Azure itself.
   Remove obsolete `DASHBOARD_API_TOKEN` after migrating clients; it is not accepted.
4. Keep the GitHub `azure` environment and its three Azure identity secrets. Identity
   `focussignal-github` needs Website Contributor on `focussignal-api`. Federation subject:
   `repo:gdawerty@145407298/CS4261_FocusSignal@1428535637:environment:azure`.
5. Review/merge Vihaan when ready, then manually run **FocusSignal Azure backend** with
   deployment enabled. It tests and builds the React/TypeScript dashboard, configures
   Python 3.12/Gunicorn, and packages the backend plus dashboard. Pushes only test/build;
   they do not deploy. `/health` checks process liveness, not DB readiness.
6. Install the updated iPhone build. Open Study account, create/sign in to an account,
   accept study consent, then start a NEW session. Existing local sessions are not
   retroactively consented or uploaded. Reopen the app to retry uploads after offline use.
7. Open the Azure site's root URL for team sign-in/dashboard, or integrate Aaron's UI
   with `/api/admin/sessions`. Test the checks below before reporting deployment complete.
8. Once all phones have migrated, execute the commented REVOKE at the end of the SQL
   migration to remove direct access to the legacy `focus_sessions` table. Review any
   existing grants/policies with Samar. Do not distribute old builds for study use.

## API contract

Every `/api/` call requires `Authorization: Bearer <Supabase user access token>`.
- PUT `/api/sessions/<uuid>`: strict envelope with `revision` (positive integer),
  `consent_version: "study-v1"`, `consent_at`, `observed_at`, and `session`. See `schema.py`
  and `tests/test_app.py` for exact field names/examples. All timestamps are ISO 8601
  with timezone. Unknown fields (including private tokens/return URLs) are rejected.
- GET `/api/sessions?limit=100&offset=0`: verified participant's sanitized history.
- GET `/api/admin/sessions?limit=100&offset=0`: team-only analytical session rows.
  Optional `mode=shortcuts|simulated|deviceActivity` and
  `condition=everyOpen|behaviorTriggered`. Paginate until fewer than limit rows return.
- GET `/auth-config`: public sign-in configuration only, no server credentials.
- GET `/health`: public process liveness.

401: missing/expired login; 403: wrong owner or non-admin; 409: stale/conflicting revision;
400: invalid payload/filter; 503: missing config or upstream problem.

The database serializes writes per session UUID. A replay of the same revision and data
is a success; a different/older payload at that revision is rejected. Existing event IDs
must remain in subsequent snapshots. iOS coalesces intermediate snapshots while retaining
all events and their IDs, and does not overwrite newer queued data when an older request
finishes. Only the account that enrolled the session can upload it. Restoring local data
from a second device is not a supported editing workflow: conflicting revisions fail
visibly rather than overwriting server data.

## Metrics and privacy

API exposes intervention counts, decisions, intent counts, ratings, optional early-ending
reasons, and optional task-return self-reports, session duration, and reopening counts/rates.
New assigned Shortcuts sessions additionally persist total reported app openings, intervention-
triggering openings, below-threshold openings, and cooldown/pending-prompt-suppressed openings.
The API validates that the four counts are complete, nonnegative, sum to the reported total,
and agree with the recorded intervention triggers. The dashboard derives interventions per
reported opening and per recorded hour in ended measured sessions (including early endings). Missing counters on older records
remain null/unknown. These values are stored inside the existing JSONB session payload, so no
database table or SQL migration is required.
Early ending is calculated from the actual end time versus the scheduled end, independent
of whether the participant selected End or Cancel. Go Back rate denominator is decisions, not interventions.
Intentional interruption rate excludes unsure/unanswered intent. Reopen rate excludes
incomplete/untracked follow-ups. Observation is limited by the snapshot's `observed_at`
and session end, never by server wall-clock/upload time. App-open reporting depends on
working Shortcuts automations; no reopening report is not proof of focus or zero usage.
App-opening counters represent only selected-app reports received through configured Shortcuts
automations. They are not complete device activity or screen time. A Continue return-link launch
can emit another indistinguishable report. Upload retries send the same session revision and do
not increment counters. App names, aliases, and return URLs are absent from the API DTO.
Missing ratings are null. Simulated-mode records are excluded from the study dashboard.
Dashboard CSV exports the currently loaded filtered study sessions.

The iPhone's explicit study DTO omits app aliases/tokens, return URLs, and freeform titles.
Participant codes must be pseudonyms. Tokens are managed by the Supabase iOS Auth SDK;
browser dashboard tokens stay in memory. The team access list is controlled only in Azure,
not editable user metadata. Enable HTTPS Only in Azure. Setup duration and assistance are
collected by the researcher during observed Shortcut setup rather than through app telemetry.

## Offline behavior and scope

Consent/owner enrollment is persisted before session creation. The existing local session
store is the source of truth; a separate protected, backup-excluded queue persists latest
sanitized upload snapshots and revisions. App/extension updates are captured when the
foreground app refreshes, including end/expiry and follow-up windows. Uploads retry about
every 30 seconds while the app is foregrounded, or via Retry uploads. iOS does not guarantee
background execution: reopen FocusSignal after a session/connection outage. First sign-in
needs internet; already signed-in participants can start sessions offline.

Local deletion does not withdraw already queued/uploaded study records; participants are
told to contact the study team for server deletion. The current study uses one account per
participant and a personal device; local UI history is device-local, not a shared-device
account vault. Existing local records are preserved for continuity but are not cloud study
records. The React/TypeScript dashboard source is in `dashboard/`; its production build is
written to `backend/static/` and served by the Azure backend. Sessions now carry optional
early-ending reasons and task-return self-reports. Condition order is summarized from each
coded participant's first recorded session. Researchers should record setup duration and
assistance while observing Shortcut setup; the participant instructions standardize the
steps but are not themselves a setup-time measurement.

## Verification

Dashboard source lives in `dashboard/`. To test and rebuild it locally:

```sh
npm ci --prefix dashboard
npm test --prefix dashboard
npm run build --prefix dashboard
```

The build writes the deployable site to `backend/static/`. Commit both dashboard source
and built assets; the backend workflow tests/builds on push, but Azure publication still
requires manually running that workflow with deployment enabled.

Run `python -m unittest discover -s tests -v` in backend after installing requirements.
Auth/upstream unit tests are mocked and do not prove live database authorization.
`tests/database_smoke.sql` is an optional transactional SQL check for ownership,
retries, stale revisions and grants after migration (ends with ROLLBACK). Before
study rollout, use two real participant accounts and one allowlisted team account:

1. Start/finish/rate on phone, check Uploaded, view own Azure history and team dashboard.
2. Airplane mode: start/finish locally, relaunch offline, verify Pending/Failed persists;
   reconnect/reopen/retry and verify one server row with all events and final ratings.
3. Replay identical upload: no duplicate row/events. Send older revision: 409. Another
   participant PUT with same session UUID: 403; their history must not show that session.
4. Ordinary participant requesting admin API: 403. Invalid token: 401. Missing server
   configuration: no data leakage. Direct anon/authenticated table reads must be denied.
5. Check incomplete follow-ups and missing ratings stay unknown. Check CSV and filters.
6. Confirm updated mobile build writes only `study_sessions` through Azure, not the legacy
   table, using Azure request logs and database entries.

Physical device/cloud checks require the migration, live credentials and deployment; they
cannot be replaced by the local unit tests or successful unsigned Xcode compilation.

## Ready-to-run ZIP deployment

GitHub Actions installs Linux Python 3.12 wheels into `vendor`, tests imports with
system site-packages disabled, then uploads source plus dependencies. Azure runs
`bash /home/site/wwwroot/startup.sh`. Both remote-build settings are false and
WEBSITE_RUN_FROM_PACKAGE is removed. This avoids the observed Oryx SDK extraction
failure and missing-dependency startup. A clean ZIP deployment removes stale build
artifacts. The deployment uses `--ignore-stack true` to prevent Python stack defaults
from invoking Oryx even when both build settings are disabled. Health verification
also checks the deployed Git commit marker, so an
old healthy instance cannot falsely satisfy the deployment check.

Do not deploy the small source-only ZIP from previous workflow runs. Launch a new
workflow run from the updated branch. No service credentials are included in the ZIP.


## Automatic participant enrollment and A/B assignment

Apply migrations in numeric order, once per Supabase environment:

1. `migrations/001_study_api.sql` creates the study-session table and save RPC.
2. `migrations/002_participant_codes.sql` creates stable account pseudonyms and retains
   prior labels in the private `study_participant_legacy_codes` table.
3. `migrations/003_experiment_assignment.sql` adds persistent Every Open / Behavior
   Triggered assignment, the enrollment API RPC, immutable session assignment checks,
   and the `assignment_type` column used to separate controlled from legacy records.

Migration 003 is additive. Existing sessions are marked `legacy`; their stored
condition and event/ratings history are not rewritten or randomized. New sessions are
marked `enrollment`, receive identity and condition from the authenticated account's
database enrollment, and cannot later change condition. A transaction-scoped advisory
lock serializes allocation; each new enrollment is assigned to the currently smaller
arm (equal-count ties are randomized), so arm counts differ by at most one.

`GET /api/participant` returns the signed-in account's `participant_code`,
`experiment_condition`, and `enrolled_at`. Azure derives the owner from the verified
Supabase bearer token; the API and database replace client-supplied participant IDs.
New non-simulated uploads must match the server assignment. Simulated local developer
sessions are not uploaded. The assignment persists across sign-ins, devices, app
reinstalls, and deployments because it is stored by Supabase Auth user ID.

The iOS app displays the assigned condition as read-only and applies it when starting
normal sessions. It caches the verified enrollment in an account-keyed, protected
Application Support file for offline starts. A never-enrolled account needs one online
connection after giving the existing study-upload consent to obtain an assignment.
Local simulated testing can still choose either condition; those sessions stay on
device and do not enter the queue. Consent remains required for study uploads.

The dashboard defaults to `assignment_type=enrollment`; its cohort filter and CSV
export can include or isolate `legacy` rows. Participant IDs in dashboard analytics
come from the database column, not the mutable session JSON. No historical rows or
authentication accounts are deleted. `migrations/optional_reset_study_data.sql` is an
explicit, destructive opt-in that deletes only FocusSignal study rows, old-label
mappings, and participant assignments; it does not delete Auth accounts/admins or
unrelated data.

Before releasing code that depends on migration 003, apply migrations 001, 002, then
003 in Supabase SQL Editor. Do not deploy the integrated API before 003 is present.
Run `tests/database_smoke.sql` only as an optional transactional check after all three
migrations; it rolls back its test users, profiles, and sessions. CI runs
`tests/migration_regression.sql` only against a disposable PostgreSQL database—never
run that file against Supabase because it creates a minimal fake Auth schema.

After applying migrations, these read-only checks confirm the schema, balance, cohort
separation, and access controls:

```sql
select column_name, data_type
from information_schema.columns
where table_schema = 'public' and table_name = 'study_participants'
  and column_name in ('participant_code', 'experiment_condition', 'enrolled_at')
order by column_name;

select experiment_condition, count(*) as participants
from public.study_participants
where experiment_condition is not null
group by experiment_condition
order by experiment_condition;

select assignment_type, count(*) as sessions
from public.study_sessions
group by assignment_type
order by assignment_type;

select
  has_table_privilege('anon', 'public.study_sessions', 'select') as anon_can_read,
  has_table_privilege('authenticated', 'public.study_sessions', 'insert') as users_can_insert_directly,
  has_function_privilege('authenticated', 'public.study_participant_enrollment(uuid)', 'execute') as users_can_assign,
  has_function_privilege('service_role', 'public.save_study_session(uuid,uuid,integer,text,timestamp with time zone,jsonb,timestamp with time zone)', 'execute') as service_role_can_save;
```

The schema query returns three rows. The allocation counts include only enrolled
accounts and should differ by no more than one. The session query reports any retained
old rows as `legacy`; new accepted study uploads are `enrollment`. The final query
should return `false, false, false, true`, respectively. No rows should be added by
these verification queries. To verify the authenticated endpoint after the Phase 4
deployment, sign in with a participant account and GET `/api/participant`; repeat the
request and compare `participant_code` and `experiment_condition`, which must remain
identical. Do not use the optional reset script as part of verification.
