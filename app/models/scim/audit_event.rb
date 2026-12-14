# frozen_string_literal: true

module Scim
  class AuditEvent < ::ApplicationRecord
    self.table_name = "scim_audit_events"
  end
end
