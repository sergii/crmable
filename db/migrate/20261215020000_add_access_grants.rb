# frozen_string_literal: true

class AddAccessGrants < ActiveRecord::Migration[8.1]
  def change
    create_table :access_grants do |t|
      t.bigint :organization_id, null: false
      t.bigint :membership_id, null: false
      t.bigint :team_id
      t.bigint :directory_id
      t.string :source_kind, null: false
      t.string :source_key, null: false, collation: "C"
      t.timestamps null: false
      t.index %i[directory_id source_kind source_key membership_id team_id],
        unique: true, nulls_not_distinct: true, name: "access_grants_source_target"
      t.index %i[membership_id organization_id team_id], name: "access_grants_member_target"
      t.index %i[team_id organization_id], name: "access_grants_team_org"
      t.check_constraint "(source_kind = 'manual' AND directory_id IS NULL AND source_key = 'manual') OR (source_kind = 'identity' AND directory_id IS NOT NULL AND team_id IS NULL) OR (source_kind = 'group' AND directory_id IS NOT NULL AND team_id IS NOT NULL)", name: "access_grants_source_shape"
    end

    add_foreign_key :access_grants, :memberships,
      column: %i[membership_id organization_id], primary_key: %i[id organization_id]
    add_foreign_key :access_grants, :teams,
      column: %i[team_id organization_id], primary_key: %i[id organization_id]
    add_foreign_key :access_grants, :scim_directories,
      column: %i[directory_id organization_id], primary_key: %i[id organization_id]
  end
end
