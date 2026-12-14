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
        link = IdentityLink.create!(directory: directory, organization_id: directory.organization_id,
          scim_id: scim_id, membership: membership)
        ReconcileDirectory.reconcile_locked!(directory)
        link
      end
    end

    def group(directory:, scim_id:, team:)
      directory.with_lock do
        require_organization!(directory, team.organization_id)
        directory.scoped_groups.find_by!(scim_id: scim_id)
        mapping = GroupMapping.create!(directory: directory, organization_id: directory.organization_id,
          scim_id: scim_id, team: team)
        ReconcileDirectory.reconcile_locked!(directory)
        mapping
      end
    end

    def remove_identity(directory:, scim_id:)
      directory.with_lock do
        IdentityLink.find_by!(directory: directory, scim_id: scim_id).destroy!
        ReconcileDirectory.reconcile_locked!(directory)
      end
    end

    def remove_group(directory:, scim_id:, team:)
      directory.with_lock do
        require_organization!(directory, team.organization_id)
        GroupMapping.find_by!(directory: directory, scim_id: scim_id, team: team).destroy!
        ReconcileDirectory.reconcile_locked!(directory)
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
