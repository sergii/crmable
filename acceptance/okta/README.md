# Okta acceptance development

Canonical sources: resolve.mjs and smoke.mjs. The production workflow embeds these sources to keep its secret-bearing job self-contained, without checkout, third-party actions or a repository token.

Local no-network checks (Node.js 22+):
```sh
node --check acceptance/okta/resolve.mjs
node --check acceptance/okta/smoke.mjs
node --test acceptance/okta/smoke.test.mjs
node acceptance/okta/sync-workflow.mjs --write
node acceptance/okta/sync-workflow.mjs
```

Do not run smoke.mjs directly with live credentials during ordinary development. Live tests remain restricted to the fixed synthetic user, main-branch acceptance environment and explicit scenario trigger. The unit tests import the module without executing network calls or loading secrets. Changes to canonical source require regeneration; CI rejects drift. The resolver remains a separate non-secret job. These focused tests cover profile restoration guards and event selection, not live provider behavior.

## Independent live readback

Configure the existing synthetic Okta SCIM bearer token as environment secret
CRMABLE_OKTA_READBACK_TOKEN in the main-only okta-acceptance environment.
Use the original token for scim.crmable.app, not the OAuth service application's
JWK, token digest, or temporary tunnel credential. This is a write-capable SCIM
credential; the verifier itself performs only GET against the fixed lab origin,
with redirects disabled. Do not paste the token into chat, source or logs.

Run user-readback first (no writes). Then profile-update-verified and
app-lifecycle-verified require independent GET before any mutation, after
the provider update/deactivation, and following restoration/reactivation.
Missing credentials fail closed before any writes. Original provider-only
scenarios remain available and must not be counted as independent readback.

Baseline readback also verifies last name, mapped email, absence of a password attribute and exactly one matching userName via a scoped SCIM list. The credential is supplied only to the three verified modes. This is not a proof of every profile attribute or direct database state.

## Group acceptance preflight

Use group-preflight to inspect GROUP_PUSH support, app-assigned groups, existing push mappings and the exact synthetic source and downstream name Scimable Acceptance Push. Existing Scimable Acceptance Users is reserved for user isolation, never for Group Push. Only existing read scopes and the existing SCIM GET verifier credential are used; no group creation, linking, membership updates or deletion. Pagination or unexpected duplicate state fails closed. A passing inventory is not group lifecycle acceptance. Source: https://help.okta.com/en-us/content/topics/users-groups-profiles/app-assignments-group-push.htm and https://developer.okta.com/docs/api/openapi/okta-management/management/tags/grouppushmapping .
