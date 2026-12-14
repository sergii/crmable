# frozen_string_literal: true

module Scim
  class GroupMapping < ::ApplicationRecord
    self.table_name = "scim_group_mappings"

    belongs_to :directory, class_name: "::ScimDirectory"
    belongs_to :organization, class_name: "::Organization"
    belongs_to :team, class_name: "::Team"

    validates :scim_id, format: { with: /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/ }
  end
end
