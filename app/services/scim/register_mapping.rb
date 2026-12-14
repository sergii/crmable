# frozen_string_literal: true

module Scim
  # Trusted application code only. A caller must already have authorization and
  # verified ownership of the supplied identity. This is not an HTTP endpoint.
  module RegisterMapping
    module_function

    def identity(directory:, scim_id:, membership:)
      directory.with_lock do
        require_organization!(directory, membership.organization_id)
        directory.scoped_users.find_by!(scim_id: scim_id)
        IdentityLink.create!(directory: directory, organization_id: directory.organization_id,
          scim_id: scim_id, membership: membership)
      end
    end

    def group(directory:, scim_id:, team:)
      directory.with_lock do
        require_organization!(directory, team.organization_id)
        directory.scoped_groups.find_by!(scim_id: scim_id)
        GroupMapping.create!(directory: directory, organization_id: directory.organization_id,
          scim_id: scim_id, team: team)
      end
    end

    def require_organization!(directory, organization_id)
      unless directory.organization_id && directory.organization_id == organization_id
        raise ArgumentError, "Directory and target organization must match"
      end
    end
    private_class_method :require_organization!
  end
end
