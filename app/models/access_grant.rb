# frozen_string_literal: true

# Application-owned access; a grant is not proof that the source is still valid.
class AccessGrant < ApplicationRecord
  belongs_to :organization
  belongs_to :membership
  belongs_to :team, optional: true
  belongs_to :directory, class_name: "ScimDirectory", optional: true

  validates :source_kind, inclusion: { in: %w[manual identity group] }
  validates :source_key, presence: true
end
