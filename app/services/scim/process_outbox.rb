# frozen_string_literal: true

module Scim
  # Claim work by serializing on the same directory row used by SCIM mutations.
  # The pending rows themselves are the durable retry mechanism.
  class ProcessOutbox
    def self.call(directory_id:, limit: 100, reconcile: ReconcileDirectory.method(:reconcile_locked!))
      raise ArgumentError, "Invalid batch size" unless limit.instance_of?(Integer) && limit.between?(1, 1000)
      ReconcileDirectory.verify_pool!
      directory = ::ScimDirectory.find(directory_id)
      directory.with_lock do
        ids = OutboxEvent.pending.where(directory_id: directory.id, organization_id: directory.organization_id)
          .order(:id).limit(limit).pluck(:id)
        next 0 if ids.empty?

        raise TypeError, "Reconciliation rejected" unless reconcile.call(directory).equal?(true)
        count = OutboxEvent.pending.where(directory_id: directory.id, id: ids).update_all(processed_at: Time.current)
        raise TypeError, "Outbox acknowledgement mismatch" unless count == ids.length
        count
      end
    end

    # A scheduler may invoke this bounded drain repeatedly. An exception leaves
    # the transaction pending; surface it to the scheduler for retry and alerting.
    def self.drain(limit: 20)
      raise ArgumentError, "Invalid directory batch size" unless limit.instance_of?(Integer) && limit.between?(1, 100)
      OutboxEvent.pending.order(:id).limit(limit).pluck(:directory_id).uniq.sum { |id| call(directory_id: id) }
    end
  end
end
