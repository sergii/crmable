# frozen_string_literal: true

# Revalidate grants against the live scoped state, not the outbox delivery order.
# Each decision uses a single PostgreSQL statement snapshot. A pending addition
# may be denied until reconciliation; a removed source cannot authorize access.
class AccessPolicy
  VALID_SOURCE = <<~SQL.freeze
    access_grants.source_kind = 'manual' OR EXISTS (
      SELECT 1 FROM scim_directories d
      JOIN scim_identity_links l ON l.directory_id = d.id AND l.organization_id = d.organization_id
      JOIN scim_users u ON u.tenant_key = d.tenant_key AND u.directory_key = d.directory_key AND u.scim_id = l.scim_id
      WHERE d.id = access_grants.directory_id AND d.organization_id = access_grants.organization_id
        AND l.membership_id = access_grants.membership_id AND u.active = TRUE
        AND (
          (access_grants.source_kind = 'identity' AND access_grants.source_key = l.scim_id)
          OR (access_grants.source_kind = 'group' AND EXISTS (
            SELECT 1 FROM scim_group_mappings g
            JOIN scim_memberships sm ON sm.tenant_key = d.tenant_key AND sm.directory_key = d.directory_key
              AND sm.group_id = g.scim_id AND sm.user_id = l.scim_id
            WHERE g.directory_id = d.id AND g.organization_id = d.organization_id
              AND g.scim_id = access_grants.source_key AND g.team_id = access_grants.team_id
          ))
        )
    )
  SQL

  SESSION = <<~SQL.freeze
    EXISTS (SELECT 1 FROM memberships m JOIN sessions s ON s.user_id = m.user_id
      WHERE m.id = access_grants.membership_id AND m.organization_id = access_grants.organization_id
        AND s.id = :session_id AND s.expires_at > :now)
  SQL

  def self.allowed?(session:, membership:, team: nil)
    return false unless session&.persisted? && membership&.persisted?
    return false if team && (!team.persisted? || team.organization_id != membership.organization_id)

    eligible = AccessGrant.where(organization_id: membership.organization_id, membership_id: membership.id)
      .where(SESSION, session_id: session.id, now: Time.current).where(VALID_SOURCE)
    organization = eligible.where(team_id: nil)
    return organization.exists? unless team

    eligible.where(team_id: team.id).where("EXISTS (#{organization.select('1').to_sql})").exists?
  end
end
