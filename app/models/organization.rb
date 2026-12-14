# frozen_string_literal: true

class Organization < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :teams
  has_many :scim_directories, class_name: "ScimDirectory"

  validates :tenant_key, :name, presence: true
end
