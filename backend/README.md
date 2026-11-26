# FocusSignal Azure backend

This branch builds on the existing iPhone Supabase integration, rather than replacing it.

Current flow: iPhone -> Supabase `focus_sessions` -> Azure API -> dashboard.
The iPhone already upserts sessions on start, explicit end, and ratings. This API
provides authenticated, paginated session summaries for Aaron's dashboard.
No schema migration or iPhone behavior is changed here.

## Run locally

```sh
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python -m unittest discover -s tests -v
python -m gunicorn --config gunicorn.conf.py 'app:create_app()'
```

GET http://localhost:8000/health returns `{"service":"FocusSignal","status":"ok"}`.
This is process liveness, NOT proof of database connectivity.

## Azure configuration

Existing resource group: `focussignal-rg`; Web App: `focussignal-api`.
Runtime: Python 3.12 on Linux.
Startup command: `python -m gunicorn --config gunicorn.conf.py "app:create_app()"`.
Build setting: `SCM_DO_BUILD_DURING_DEPLOYMENT=true`.

In Azure Environment variables configure:

- `SUPABASE_URL`: the existing project's HTTPS URL (see `.env.example`).
- `SUPABASE_SERVER_KEY`: Supabase legacy service-role JWT, server-side only.
- `DASHBOARD_API_TOKEN`: a generated random team-only token (at least 32 random bytes).
- `DASHBOARD_ORIGIN`: exact deployed dashboard origin, without a trailing slash.

Do not commit credentials. `.env.example` is a template only; the server reads process
environment variables, not `.env` files. The public key in the existing iPhone source
is not a substitute for the backend service credential.

The team token is a prototype admin credential, NOT participant authentication.
Dashboard users enter it at runtime; do not embed it in browser build variables,
commit it, or put it in URLs. Prefer keeping it in memory. The Supabase service-role
key bypasses RLS and must remain exclusively on Azure. Replace the shared admin token
with individual team login before widening dashboard access.

## GitHub deployment

Workflow: **FocusSignal Azure backend**. Pushes and PRs run tests only.
Deployment requires manually selecting `deploy` in Run workflow on Vihaan or main.
Because GitHub may not expose a new dispatch workflow until it exists on the default
branch, merge the reviewed workflow to main before using the Actions Run workflow UI.
Do not also generate a competing Deployment Center workflow.

Configure a GitHub environment named `azure` and Azure federated identity credentials:

- GitHub OIDC issuer: `https://token.actions.githubusercontent.com`
- Subject: `repo:gdawerty/CS4261_FocusSignal:environment:azure`
- Audience: `api://AzureADTokenExchange`
- Give the identity Website Contributor access to the existing FocusSignal Web App.
- Add environment secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`.

Run workflow with deploy enabled. It tests, packages only the three backend runtime
files, configures the existing Web App, deploys, and checks `/health`. No iOS sources,
.env files, test data, or signing material are included in the archive.

Reference: https://learn.microsoft.com/en-us/azure/app-service/deploy-github-actions

## API contract for Aaron

`GET /api/sessions?limit=100&offset=0&condition=behaviorTriggered`

Header: `Authorization: Bearer <DASHBOARD_API_TOKEN>`.
`condition` is optional (`everyOpen` or `behaviorTriggered`). Limit is 1-100;
offset is nonnegative. Continue fetching pages until fewer than limit rows return.

Response:

```json
{"sessions": [{"id": "UUID", "participant_code": "P01", "mode": "shortcuts",
"experiment_condition": "behaviorTriggered", "started_at": "ISO timestamp",
"ended_at": null, "status": "active", "attempt_count": 0, "unlock_count": 0}],
"limit": 100, "offset": 0}
```

These columns follow `App/SupabaseManager.swift`. Despite its name, `attempt_count`
in that implementation is the number of trigger episodes, not all app openings;
`unlock_count` counts Continue decisions. The full `session_data` JSON, titles,
application tokens, and return URLs are intentionally not exposed.

Responses: 401 missing/wrong team token; 400 invalid pagination/condition;
503 missing server configuration; 502 database error with upstream details hidden.
No token/database configuration is needed for `/health`.

## Remaining integration work

- Samar must confirm the actual SQL schema and RLS policies; neither is in the repo.
  The iPhone currently selects all visible rows without a participant filter. The
  access policies and participant authentication must be verified before real study use.
- Current iPhone uploads pass the entire FocusSession JSON, potentially including
  active application tokens/return URLs. Agree on a sanitized study payload.
- Retry/offline upload recovery, ordered updates, expiry updates, and cloud deletion
  are not implemented by this API. Existing `Delete All Local Data` is local only.
- Add intent/reopen/rating aggregate endpoints after confirming session_data encoding
  and study eligibility rules with Samar. Do not mix demo/synthetic and actual data.
- Verify Azure -> Supabase using authorized requests and real phone-created sessions.
  Unit tests use mocked HTTP and do not prove live access or physical-device behavior.

The dashboard, participant authentication, and complete study sync are not finished
by this initial deployment/API change.
