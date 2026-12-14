# frozen_string_literal: true

require "set"

module Scim
  # Rebuild only grants owned by one directory, never manual or other sources.
  class ReconcileDirectory
    def self.call(directory_id:)
      verify_pool!
      directory = ::ScimDirectory.find(directory_id)
      directory.with_lock { reconcile_locked!(directory) }
    end

    def self.reconcile_locked!(directory)
      verify_pool!
      raise TypeError, "Directory transaction required" unless directory.class.connection_pool.with_connection(&:transaction_open?)
      raise ArgumentError, "Organization-bound directory required" unless directory.organization_id

      keys = { tenant_key: directory.tenant_key, directory_key: directory.directory_key }
      links = IdentityLink.where(directory_id: directory.id, organization_id: directory.organization_id)
        .where(scim_id: directory.scoped_users.where(active: true).select(:scim_id))
      mappings = GroupMapping.where(directory_id: directory.id, organization_id: directory.organization_id)
        .where(scim_id: directory.scoped_groups.select(:scim_id))
      desired = Set.new
      links.pluck(:scim_id, :membership_id).each { |id, member| desired.add(["identity", id, member, nil]) }
      link_members = links.pluck(:scim_id, :membership_id).to_h
      group_teams = mappings.pluck(:scim_id, :team_id).group_by(&:first)
      ::ScimMembership.where(keys).where(group_id: mappings.select(:scim_id), user_id: links.select(:scim_id))
        .pluck(:group_id, :user_id).each do |group, user|
        group_teams.fetch(group).each { |_, team| desired.add(["group", group, link_members.fetch(user), team]) }
      end
      grants = ::AccessGrant.where(directory_id: directory.id, organization_id: directory.organization_id)
      actual = grants.pluck(:source_kind, :source_key, :membership_id, :team_id, :id)
      stale = []
      actual.each do |kind, key, member, team, id|
        stale << id unless desired.delete?([kind, key, member, team])
      end
      grants.where(id: stale).delete_all unless stale.empty?
      desired.each do |kind, key, member, team|
        grants.create!(source_kind: kind, source_key: key, membership_id: member, team_id: team)
      end
      true
    end

    def self.verify_pool!
      pool = ::ScimDirectory.connection_pool
      unless [::ScimUser, ::ScimGroup, ::ScimMembership, IdentityLink, GroupMapping, OutboxEvent, ::AccessGrant].all? { |model| model.connection_pool.equal?(pool) }
        raise TypeError, "Reconciliation requires one database pool"
      end
    end
  end
end
