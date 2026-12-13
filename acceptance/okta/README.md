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
