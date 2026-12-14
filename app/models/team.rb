# frozen_string_literal: true

class Team < ApplicationRecord
  belongs_to :organization

  validates :name, presence: true
end
