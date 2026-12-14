# Architecture

A small Rails monolith with PostgreSQL. CRM business features stay minimal: companies, contacts and notes. Enterprise identity is the point of the example.

- Foundation: local authentication, expiring database sessions, health and CI.
- Organizations: users, memberships, tenant-scoped CRM data and explicit access policies.
- Identity: stable external subject bindings, separate directory and membership lifecycles.
- Provisioning: Scimable as an external dependency; scoped credentials, Users and Groups adapters, atomic writes.
- SSO: verified OIDC first, SAML later; no implicit account linking by email alone.
- Groups: explicit group-to-role mapping, least privilege and organization-scoped access revocation.
- Audit: transactional records, safe diagnostics and optional outbox delivery.
- Acceptance: real Okta and Entra directories over a test HTTPS tunnel, then staging.

An identity-provider login never bypasses membership authorization. Deactivation in one organization must not disable another. All external claims, credentials, and tenant boundaries require explicit validation. Use synthetic data only until acceptance is complete.

## R6.3 candidate

See [identity foundation](identity-foundation.md) for the proposed organization/directory binding and source mapping contract. Access grants and reconciliation are separate work.
