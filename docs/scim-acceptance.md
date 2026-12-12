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
