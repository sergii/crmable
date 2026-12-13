# R3: SCIM acceptance host

This is a disposable, opt-in reference mount, not a production IAM or SSO deployment.
Scimable is pinned to b86b4e2d74e58fe0d22db8cc5b676e19d9b4da87.
Two independent directory scopes use one PostgreSQL database and one /scim/v2
endpoint. Provisioned directory users are not local login accounts or memberships.
Deactivation only affects directory state; application access revocation is not established.

## Local preparation

Use an empty disposable PostgreSQL database, Ruby 4.0.10 and Bundler 4.0.20.
Run bundle install, bin/rails db:migrate, bin/rails test.
Create the two directory rows explicitly:

```sh
bin/rails runner 'ScimDirectory.find_or_create_by!(tenant_key: "r3-okta", directory_key: "okta"); ScimDirectory.find_or_create_by!(tenant_key: "r3-entra", directory_key: "entra")'
```

Generate separate high-entropy bearer secrets in a trusted secret manager
(at least 32 random bytes, URL-safe encoding). Store only their lowercase
SHA-256 hex digests as CRMABLE_OKTA_TOKEN_SHA256 and CRMABLE_ENTRA_TOKEN_SHA256.
Never put the secrets in source, URLs, shell history, test evidence or logs.
Set CRMABLE_SCIM_ENABLED=1 to enable the endpoint. Missing or ambiguous
credentials fail closed. To revoke, remove the digest and restart all deployed
workers. This environment-based configuration is not a production credential store.

## HTTPS acceptance

Deploy only synthetic data, using a disposable database and the existing
production configuration with RAILS_ENV=production, DATABASE_URL,
SECRET_KEY_BASE and CRMABLE_PUBLIC_HOST configured securely. Use a trusted
HTTPS reverse proxy/tunnel with correct forwarded scheme and host validation.
Expose only /scim/v2, not local login routes. Enforce edge request limits and
redact Authorization, request/response payloads and query strings in logs.
Do not enable public traffic until local/CI acceptance passes and the deployment
owner verifies the proxy and controls. No deployment or tenant creation is
performed by this PR.

Use the exact same HTTPS SCIM base URL for both providers, but distinct bearer
tokens. Configure Okta private SCIM integration and Entra non-gallery enterprise
application. Start with minimal mappings: userName, active, Group displayName and
direct members. The pinned Rails adapter does not store externalId, profile,
enterprise attributes or nested groups. Provider-required attributes, reference
formatting, discovery flags and provider PATCH deviations may block acceptance.
Do not silently strip or rewrite their requests to claim compatibility.

## Evidence

Run the real-provider matrix below separately with both providers. Record
provider, timestamp, exact deployed commit, sanitized operation/status and
observed DB result. Local integration tests are synthetic, not live evidence.

| Scenario | Okta | Entra |
|---|---|---|
| Test connection | Not run | Not run |
| User provisioning | Not run | Not run |
| Existing directory user matching | Not run | Not run |
| User update | Not run | Not run |
| Deactivation | Not run | Not run |
| Reactivation | Not run | Not run |
| Group provisioning | Not run | Not run |
| Add member | Not run | Not run |
| Remove member | Not run | Not run |
| Repeat sync without duplicates | Not run | Not run |
| Invalid/revoked credential | Not run | Not run |
| Cross-tenant isolation | Not run | Not run |

Existing user matching means a scoped directory user, never automatic linking of
a preexisting local account by email. A rejected provider-required operation is
a failed scenario; unavailable tenant access is blocked, not passed. No gallery
publication, new provider support, RLS, or GA/security certification is implied.

## Ephemeral GitHub Actions laboratory

The workflow `.github/workflows/live-provider-lab.yml` runs a short public HTTPS
smoke test on repository-owned PRs changing the lab. After merge, use Actions >
Ephemeral SCIM Lab > Run workflow on main. Choose smoke first. It creates an
empty PostgreSQL service, generates random disposable credentials, runs only the
SCIM Rack mount on loopback, and opens a temporary Quick Tunnel. It verifies TLS,
discovery, authenticated list, credential rejection, login-route rejection,
scoped create/read/delete and cross-directory denial. No real IdP is involved.

For live mode, first verify the smoke result and configure two separate GitHub
Actions repository secrets, CRMABLE_LAB_OKTA_TOKEN and CRMABLE_LAB_ENTRA_TOKEN,
using independently generated high-entropy URL-safe values (43–128 characters).
Keep the original values in your trusted secret manager for entry into the
respective test IdP. Never share them in chat, workflow inputs or logs. Select a
30, 60 or 120 minute window on main; the temporary base URL is printed in the job
summary. Use only synthetic directory objects. The public repository's workflow
logs and artifacts are not private. Only method, resource category, status,
smoke outcomes and aggregate database counts are retained; no raw HTTP payloads,
query strings, identifiers or credentials. No credential is output by the job.

Live mode validates public HTTPS connection, then allows provider requests for the
selected interval. It does not automatically assert the 24 live scenarios; record
provider-side evidence separately. The process-local global request budget is a
lab guard, not edge DoS protection. No full Rails login surface is exposed. The
Quick Tunnel has no uptime guarantee and changes URL each run. If it cannot be
established or the provider rejects it, report blocked and consider a named tunnel
or short-lived hosted service. Cancel the job to shut down the runner and tunnel;
normal exit collects aggregate evidence and removes local temporary files. A
cancelled run may not retain complete evidence. Do not deploy customer data.

Cloudflared Linux x64 2026.11.0 is pinned to its published SHA-256 from
https://github.com/cloudflare/cloudflared/releases/tag/2026.11.0. No Cloudflare
account or purchased VPS is required for the Quick Tunnel experiment.

## Updated evidence: 2026-12-13 UTC

The initial matrix above is historical. Okta live connection and user provisioning were established, independent readback passed (49115895254), profile update/restoration passed (49118251462), deactivation/reactivation with stable SCIM ID passed (49119331121), and full Group lifecycle plus cleanup passed (49172562667). Actual pinned revision: 86d8f6a20aee1a7c6c35205b3c9679ebe6623633. Existing-user first-match and application-session revocation are not established. Live security evidence is tracked separately in the security-closeout run. Microsoft Entra live provider acceptance is blocked by tenant registration, not a passed test. Reference Rails cross-directory and revoked-token checks remain separate evidence. Comparison against other gems follows Okta; no GA authorization.
