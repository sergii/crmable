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

## Group lifecycle (explicit write scenario)

Requires okta.apps.manage and okta.groups.manage in addition to the established read scopes. Uses only the isolated synthetic app and Alice. Both dedicated group names must be absent in Okta and SCIM before mutation. Source group ownership requires the unique per-run description marker; no assignment groups are modified. Create source, push a new target, add/remove Alice, rename, pause/resume mapping and independently read back stable ID and exact membership. Cleanup only the owned mapping and independently identified downstream group, then the owned source. If ownership is ambiguous, stop and report manual cleanup rather than deleting unknown data. Never rerun a write workflow attempt; inspect remnants before a fresh trigger. Provider success and downstream SCIM state are separate; cross-tenant verification remains separate. API refs: https://developer.okta.com/docs/api/openapi/okta-management/management/tags/grouppushmapping and https://developer.okta.com/docs/api/openapi/okta-management/management/tags/group .

Resynchronization changes Alice's membership while the mapping is paused, confirms the old downstream state, then observes convergence after resuming. Cleanup requires the original mapping target identifier as well as the observed SCIM group identifier. The offline fixture exercises the entire control flow; only live execution establishes provider compatibility.

## Explicit orphan recovery

The group-recovery scenario is an incident-specific recovery for run #3 (2026-12-13 16:20:54–57 UTC). It uses the existing read scopes and groups.manage, the exact original synthetic name, UUID v4 description marker, creation window, empty membership, zero app assignments, complete target-app mapping inventory, and empty SCIM namespaces. Checks repeat before deletion. It refuses ambiguous or foreign objects and verifies deletion via GET and search, then verifies Alice again. No group creation or downstream writes. Already-clean is a no-op. This is not a general-purpose cleanup and does not cover every partial lifecycle failure. Remove the incident-specific mode after recovery or require a new reviewed recovery authorization for future incidents.

Run #5 recovery is additionally authorized for the exact observed source creation window (2026-12-13 17:23:58–17:24:01 UTC). The only permitted nonempty membership is the independently resolved synthetic Alice. The original run #3 still requires empty membership. Both require no mappings in the target app, no assignments, no downstream groups and repeated ownership verification before deletion.

Run #6 recovery adds the exact observed creation window (2026-12-13 17:45:25–28 UTC), with the same empty/Alice-only membership and all ownership, assignment, mapping and downstream guards. This enables a fresh live test of Scimable's generic Group PATCH echoed-ID fix. The new gem revision is f47ab4f4ede288cdee78535327dde3c79f261e25 (Scimable PR #21); dependency metadata is unchanged.

Run #7 confirmed the echoed-ID fix (PATCH 200) and observed a subsequent member add containing a display label (PATCH 400). Pin Scimable PR #22 at 86d8f6a20aee1a7c6c35205b3c9679ebe6623633. The read-only preflight confirmed one dedicated source, zero mappings, zero downstream groups. Recovery adds only the observed creation window (2026-12-13 20:38:19–22 UTC), retaining all ownership and empty/Alice-only membership checks.

Run #8 proved member add/remove, rename, stable ID and pause/resume convergence, with all SCIM PATCH requests returning 200 and DELETE returning 204. Cleanup failure is not yet localized. The original preflight only searched the original name, so its zero counts did not rule out a renamed orphan. Inventory now checks both names, recovery permits only the exact Run #8 creation window and empty source, and cleanup polls mapping detail/list and downstream state after successful DELETE, logs the HTTP status and fixed stage labels. Okta documents 204; 200/202 are treated only as provisional success requiring independent deletion proof. No Scimable or runtime application changes.

## R3 Okta functional closeout

Run #9 (49172562667) passed end-to-end user baseline, Group Push, member add/remove, rename, stable ID, pause/resume, uniqueness and final cleanup. The live mapping DELETE returned HTTP 200; independent mapping/SCIM readback and source absence proved deletion. Scimable revision 86d8f6a20aee1a7c6c35205b3c9679ebe6623633.

`security-closeout` uses the fixed Render HTTPS endpoint and only fresh UUID-labelled synthetic resources, not changes to Alice or existing groups. It verifies absent/unknown bearer rejection, rejected multi-operation group PATCH with unchanged readback, cleanup and Alice baseline. If the original second SCIM token is available in the protected environment as `CRMABLE_ENTRA_READBACK_TOKEN`, it also verifies distinct scope lists, cross-scope reads/mutations/deletion and membership denial in both directions. This is a SCIM lab credential, not Microsoft registration. No token rotation or credential disclosure; missing second token is explicitly BLOCKED. Live revocation remains NOT RUN; the Rails suite covers revoked credentials. A successful workflow without the second token does not establish live cross-tenant isolation. No SSO session revocation or Entra provider acceptance implied.
