# CRMable

A minimal Rails reference application for enterprise identity and access management.

Ruby 4, Rails 8.1, PostgreSQL. Local authentication plus an opt-in SCIM acceptance endpoint using the pinned Scimable gem. The directory store is intentionally separate from local login accounts. Full organization membership, SSO and application-role mapping remain planned. Not production ready.

## Run locally

```sh
bundle install
bin/rails db:prepare
CRMABLE_DEMO_EMAIL=alice@example.test CRMABLE_DEMO_PASSWORD='choose-a-local-password' bin/rails db:seed
bin/rails server
bin/rails test
```

Use a local PostgreSQL server or set `DATABASE_URL`. No default credentials or public registration. The SCIM endpoint is disabled by default. See [R3 acceptance runbook](docs/scim-acceptance.md) for disposable PostgreSQL and HTTPS setup, scope and limitations.

MIT licensed.
