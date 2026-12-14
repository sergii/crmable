# frozen_string_literal: true

module Scim
  class OutboxEvent < ::ApplicationRecord
    self.table_name = "scim_outbox_events"

    belongs_to :directory, class_name: "::ScimDirectory"
    belongs_to :organization, class_name: "::Organization"

    validates :resource_type, inclusion: { in: %w[user group] }
    validates :operation, inclusion: { in: %w[create replace patch remove] }
    validates :scim_id, format: { with: /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/ }

    scope :pending, -> { where(processed_at: nil) }
  end
end
