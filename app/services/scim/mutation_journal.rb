# frozen_string_literal: true

require "json"
require "scimable/enterprise"

module Scim
  # Install only on a mount with explicitly organization-bound directories.
  # This callable is invoked inside the dedicated storage mutation transaction.
  class MutationJournal
    def initialize(audit_key:)
      unless audit_key.is_a?(String) && audit_key.bytesize >= 32
        raise ArgumentError, "A separate audit key is required"
      end
      @audit_key = audit_key.dup.freeze
      @pool = ::ScimDirectory.connection_pool
      verify_pool!
    end

    def inspect = "#<Scim::MutationJournal [redacted]>"

    def call(principal:, resource_type:, operation:, resource_id:, response:)
      verify_pool!
      @pool.with_connection do |db|
        raise TypeError, "Mutation journal requires an open transaction" unless db.transaction_open?
        scope = principal.scope
        directory = ::ScimDirectory.unscoped.find_by!(tenant_key: scope.tenant_key,
          directory_key: scope.directory_key)
        raise TypeError, "Directory must be bound to an organization" unless directory.organization_id

        # A per-call closure avoids shared mutable state across concurrent requests.
        event_id = nil
        audit = Scimable::Enterprise::MutationJournal.new(key: @audit_key, audit: ->(event) {
          persist_audit(event)
          event_id = event.event_id
          true
        })
        audit.call(principal: principal, resource_type: resource_type,
          operation: operation, resource_id: resource_id, response: response)
        id = resource_id || JSON.parse(response.fetch(2).fetch(0)).fetch("id")
        persist_outbox(event_id: event_id, directory_id: directory.id,
          organization_id: directory.organization_id, resource_type: resource_type.to_s,
          scim_id: id, operation: operation.to_s)
        true
      end
    end

    private

    def verify_pool!
      unless [::ScimDirectory, ::ScimUser, ::ScimGroup, ::ScimMembership, AuditEvent, OutboxEvent].all? { |model| model.connection_pool.equal?(@pool) }
        raise TypeError, "Mutation journal requires the dedicated storage pool"
      end
    end

    def persist_audit(event)
      AuditEvent.create!(event_id: event.event_id, payload: event.to_h)
    end

    def persist_outbox(**attributes)
      OutboxEvent.create!(**attributes)
    end
  end
end
