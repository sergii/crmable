# R3 Render Free Lab

This is a disposable SCIM-only acceptance deployment, not a production CRM.
It is separate from the GitHub Actions ephemeral lab. The Render workspace is
crmable. The proposed custom hostname is scim.crmable.app. The apex domain and
Porkbun mail forwarding are untouched.

## Infrastructure

Review render.yaml as a Render Blueprint before approving its first sync.
One Frankfurt free Ruby web service and one free PostgreSQL 17 instance, with
external database access denied, no paid services, no persistent disk, automatic
deploys disabled. Use a manual Blueprint sync and deploy after merging changes.
Ruby and Bundler are pinned in the repository. Free services cannot use a
pre-deploy command; migrations and idempotent directory setup run at startup
before the listener opens. No local login seed or business accounts are exposed.
The initial SCIM endpoint is disabled; /up checks database reachability.

The initial plan may target the PR branch for review only. After CI and merge,
change the Blueprint to main, re-plan and obtain approval before applying.
No live provider acceptance is implied by successful deployment.

## DNS

After approval and resource creation, use the exact hostname shown by Render:
Porkbun DNS Records, add CNAME, host scim, answer the assigned onrender.com
hostname, TTL 600. Do not replace MX or other records. Verify the custom domain
in Render and wait for managed TLS; do not use a guessed service name.
Use only HTTPS for SCIM. The Render edge terminates TLS. The Rack lab allows
the configured custom hostname and Render's assigned external hostname only.

## Enable SCIM

Create two independent random 32-byte bearer tokens in a trusted local secret
manager. Keep the original token values only for the respective IdP.
Compute lowercase SHA-256 digests locally (hash the exact token without a
trailing newline), then add CRMABLE_OKTA_TOKEN_SHA256 and
CRMABLE_ENTRA_TOKEN_SHA256 on the web service Environment page. Set
CRMABLE_SCIM_ENABLED=1 and redeploy. Never commit or paste raw tokens into chat.
Startup refuses enabled mode with missing, malformed or equal digests.
Only synthetic directory users/groups; no application-account linking.
Revoke by disabling the endpoint or changing the respective digest and redeploy.

Verify /up, rejected login routes, missing/invalid credentials, authenticated
discovery, CRUD and isolation with separate test credentials before IdP tests.
Logs contain method, resource category and status only for dispatched SCIM
requests. The process-local request budget is a lab guard, not edge protection.
Render free service sleeps after 15 minutes and may take about a minute to wake;
wake it before manual IdP tests. Free PostgreSQL expires after 30 days. No SLA
or production use; do not upgrade paid resources without explicit approval.
See https://render.com/docs/free and docs/scim-acceptance.md.

## Temporary Okta create diagnostics

The first live Okta connection succeeded but user creation returned HTTP 400.
For synthetic test data only, set CRMABLE_SCIM_DIAGNOSTICS=1 and redeploy to
record known attribute names and JSON types for rejected POST /Users and
PUT /Users/{id} requests. The method category is recorded as create or replace;
resource identifiers and raw request values are not emitted.
Only bytes already read by the protocol are inspected, capped at 128 KiB.
Unknown names are counted, values are never emitted, and the SCIM response
is unchanged. Disable the flag and redeploy after collecting the failure shape.
Do not use this diagnostic mode with real customer data. A captured shape is
not a complete raw request or proof of the exact rejected attribute.

## Okta profile acceptance

Scimable is pinned to a2ed3a99a4bd8810311ef6d30ca3faf5acb86cdc. The additive migration introduces nullable case-exact external_id and non-null JSON scim_profile, without linking local login users. The explicit Okta create-only compatibility option discards a validated unused password without passing it to host policy or storage. Profile filtering is not broadly enabled by JSON storage; supported filters remain bounded by the adapter mapping. Keep diagnostics disabled on Render. Real Okta retry and scoped resource verification are required before OKTA-02 can pass.
