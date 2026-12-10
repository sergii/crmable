# CRMable

A minimal Rails reference application for enterprise identity and access management.

Ruby 4, Rails 8.1, PostgreSQL. Local authentication is the foundation; organizations, SCIM (Scimable), SSO and group synchronization are planned. Not production ready.

## Run locally

```sh
bundle install
bin/rails db:prepare
CRMABLE_DEMO_EMAIL=alice@example.test CRMABLE_DEMO_PASSWORD='choose-a-local-password' bin/rails db:seed
bin/rails server
bin/rails test
```

Use a local PostgreSQL server or set `DATABASE_URL`. No default credentials or public registration. Do not expose this development instance to an identity provider yet.

MIT licensed.
