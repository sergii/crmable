# frozen_string_literal: true

class AddIdentityFoundation < ActiveRecord::Migration[8.1]
  def change
    create_table :organizations do |t|
      t.string :tenant_key, null: false, collation: "C"
      t.string :name, null: false
      t.timestamps
    end
    add_index :organizations, :tenant_key, unique: true
    add_index :organizations, %i[id tenant_key], unique: true, name: "organizations_id_tenant"

    create_table :memberships do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :memberships, %i[organization_id user_id], unique: true, name: "memberships_org_user"
    add_index :memberships, %i[id organization_id], unique: true, name: "memberships_id_org"

    create_table :teams do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.timestamps
    end
    add_index :teams, %i[organization_id name], unique: true, name: "teams_org_name"
    add_index :teams, %i[id organization_id], unique: true, name: "teams_id_org"

    # Existing isolated lab directories remain unbound. Never infer an organization.
    add_reference :scim_directories, :organization, null: true
    add_index :scim_directories, %i[id organization_id], unique: true, name: "scim_directories_id_org"
    add_foreign_key :scim_directories, :organizations,
      column: %i[organization_id tenant_key], primary_key: %i[id tenant_key]

    create_table :scim_identity_links do |t|
      t.bigint :directory_id, null: false
      t.bigint :organization_id, null: false
      t.string :scim_id, null: false, collation: "C"
      t.bigint :membership_id, null: false
      t.timestamps
    end
    add_index :scim_identity_links, %i[directory_id scim_id], unique: true, name: "scim_identity_links_source"
    add_index :scim_identity_links, %i[membership_id organization_id], name: "scim_identity_links_membership"
    add_foreign_key :scim_identity_links, :scim_directories,
      column: %i[directory_id organization_id], primary_key: %i[id organization_id]
    add_foreign_key :scim_identity_links, :memberships,
      column: %i[membership_id organization_id], primary_key: %i[id organization_id]

    # Retain source identity after SCIM DELETE for later reconciliation.
    create_table :scim_group_mappings do |t|
      t.bigint :directory_id, null: false
      t.bigint :organization_id, null: false
      t.string :scim_id, null: false, collation: "C"
      t.bigint :team_id, null: false
      t.timestamps
    end
    add_index :scim_group_mappings, %i[directory_id scim_id team_id], unique: true, name: "scim_group_mappings_source_team"
    add_index :scim_group_mappings, %i[team_id organization_id], name: "scim_group_mappings_team"
    add_foreign_key :scim_group_mappings, :scim_directories,
      column: %i[directory_id organization_id], primary_key: %i[id organization_id]
    add_foreign_key :scim_group_mappings, :teams,
      column: %i[team_id organization_id], primary_key: %i[id organization_id]
  end
end
