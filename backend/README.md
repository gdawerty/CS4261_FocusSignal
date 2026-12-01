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
Early ending is calculated from the actual end time versus the scheduled end, independent
of whether the participant selected End or Cancel. Go Back rate denominator is decisions, not interventions.
Intentional interruption rate excludes unsure/unanswered intent. Reopen rate excludes
incomplete/untracked follow-ups. Observation is limited by the snapshot's `observed_at`
and session end, never by server wall-clock/upload time. App-open reporting depends on
working Shortcuts automations; no reopening report is not proof of focus or zero usage.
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


## Automatic participant codes (migration 002)

Before deploying this revision, run `migrations/002_participant_codes.sql` in Supabase
SQL Editor after migration 001. No new Azure settings are needed. This creates a
private account-to-code mapping and backfills existing `study_sessions` with the
same random code for each owner. Manual labels in cloud records are replaced;
old downloaded CSVs and local history labels are not rewritten. Original cloud labels are retained in the private `study_participant_legacy_codes`
table for reconciling earlier research notes and exports. This table is not exposed
to participants or dashboard clients.

`GET /api/participant` returns `{"participant_code":"P-..."}` for the signed-in
account only. Both the API and save RPC override client-supplied participant codes.
The code persists in the database across sessions, devices, sign-outs and deployments;
it is pseudonymous, not anonymous. The dashboard needs no change: its existing
`participant_code` field now contains the assigned code. Existing upload revisions
remain valid, including retries from older clients with manual codes.

The iPhone displays the code read-only in Study account and caches it by account for
offline starts. First enrollment needs an online code fetch; if it fails, use Get study
code or Retry uploads after reconnecting. Switching accounts never reuses the other
account's cached code. New local sessions use the assigned code. Old local records
keep their original labels; their uploaded records use the canonical server code.

Rollout: apply migration 002, deploy backend, then install the updated iOS build.
Do not deploy the API before the migration: missing code RPC fails closed with 503.
Run `tests/database_smoke.sql` after both migrations (all test changes roll back).
Verify two accounts get different codes, repeat sign-in gets the same code, and new
phone sessions match the code shown in the dashboard. No manual participant entry
is needed in the updated app.

Database regression checks run in CI against an isolated PostgreSQL instance, including
legacy uploads, migration reruns, preserved events/ratings and idempotent retries.
Never run `tests/migration_regression.sql` against a real Supabase project: it creates
a minimal fake Auth schema specifically for a disposable test database.
