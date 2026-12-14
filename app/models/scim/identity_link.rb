# frozen_string_literal: true

module Scim
  class IdentityLink < ::ApplicationRecord
    self.table_name = "scim_identity_links"

    belongs_to :directory, class_name: "::ScimDirectory"
    belongs_to :organization, class_name: "::Organization"
    belongs_to :membership, class_name: "::Membership"

    validates :scim_id, format: { with: /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/ }
  end
end
