# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_15_020000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "access_grants", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "membership_id", null: false
    t.bigint "team_id"
    t.bigint "directory_id"
    t.string "source_kind", null: false
    t.string "source_key", null: false, collation: "C"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["directory_id", "source_kind", "source_key", "membership_id", "team_id"], name: "access_grants_source_target", unique: true, nulls_not_distinct: true
    t.index ["membership_id", "organization_id", "team_id"], name: "access_grants_member_target"
    t.index ["team_id", "organization_id"], name: "access_grants_team_org"
    t.check_constraint "source_kind::text = 'manual'::text AND directory_id IS NULL AND source_key::text = 'manual'::text OR source_kind::text = 'identity'::text AND directory_id IS NOT NULL AND team_id IS NULL OR source_kind::text = 'group'::text AND directory_id IS NOT NULL AND team_id IS NOT NULL", name: "access_grants_source_shape"
  end

  create_table "memberships", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "organization_id"], name: "memberships_id_org", unique: true
    t.index ["organization_id", "user_id"], name: "memberships_org_user", unique: true
    t.index ["organization_id"], name: "index_memberships_on_organization_id"
    t.index ["user_id"], name: "index_memberships_on_user_id"
  end

  create_table "organizations", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "tenant_key"], name: "organizations_id_tenant", unique: true
    t.index ["tenant_key"], name: "index_organizations_on_tenant_key", unique: true
  end

  create_table "scim_audit_events", force: :cascade do |t|
    t.string "event_id", null: false
    t.jsonb "payload", null: false
    t.datetime "created_at", null: false
    t.index ["event_id"], name: "index_scim_audit_events_on_event_id", unique: true
  end

  create_table "scim_directories", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.bigint "organization_id"
    t.index ["id", "organization_id"], name: "scim_directories_id_org", unique: true
    t.index ["organization_id"], name: "index_scim_directories_on_organization_id"
    t.index ["tenant_key", "directory_key"], name: "scim_directory_scope", unique: true
  end

  create_table "scim_group_mappings", force: :cascade do |t|
    t.bigint "directory_id", null: false
    t.bigint "organization_id", null: false
    t.string "scim_id", null: false, collation: "C"
    t.bigint "team_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["directory_id", "scim_id", "team_id"], name: "scim_group_mappings_source_team", unique: true
    t.index ["team_id", "organization_id"], name: "scim_group_mappings_team"
  end

  create_table "scim_groups", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.string "scim_id", null: false, collation: "C"
    t.string "display_name", null: false, collation: "C"
    t.string "name_key", null: false, collation: "C"
    t.index ["tenant_key", "directory_key", "name_key"], name: "scim_groups_scope_name"
    t.index ["tenant_key", "directory_key", "scim_id"], name: "scim_groups_scope_id", unique: true
  end

  create_table "scim_identity_links", force: :cascade do |t|
    t.bigint "directory_id", null: false
    t.bigint "organization_id", null: false
    t.string "scim_id", null: false, collation: "C"
    t.bigint "membership_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["directory_id", "scim_id"], name: "scim_identity_links_source", unique: true
    t.index ["membership_id", "organization_id"], name: "scim_identity_links_membership"
  end

  create_table "scim_memberships", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.string "group_id", null: false, collation: "C"
    t.string "user_id", null: false, collation: "C"
    t.index ["tenant_key", "directory_key", "group_id", "user_id"], name: "scim_membership_scope_group_user", unique: true
    t.index ["tenant_key", "directory_key", "user_id", "group_id"], name: "scim_membership_scope_user_group"
  end

  create_table "scim_outbox_events", force: :cascade do |t|
    t.string "event_id", null: false
    t.bigint "directory_id", null: false
    t.bigint "organization_id", null: false
    t.string "resource_type", null: false
    t.string "scim_id", null: false, collation: "C"
    t.string "operation", null: false
    t.datetime "created_at", null: false
    t.datetime "processed_at"
    t.index ["directory_id", "processed_at", "id"], name: "scim_outbox_directory_pending"
    t.index ["event_id"], name: "index_scim_outbox_events_on_event_id", unique: true
  end

  create_table "scim_users", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.string "scim_id", null: false, collation: "C"
    t.string "user_name", null: false, collation: "C"
    t.string "name_key", null: false, collation: "C"
    t.boolean "active", default: true, null: false
    t.string "external_id", collation: "C"
    t.json "scim_profile", default: {}, null: false
    t.index ["tenant_key", "directory_key", "external_id"], name: "scim_users_scope_external_id"
    t.index ["tenant_key", "directory_key", "name_key"], name: "scim_users_scope_name", unique: true
    t.index ["tenant_key", "directory_key", "scim_id"], name: "scim_users_scope_id", unique: true
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "teams", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "organization_id"], name: "teams_id_org", unique: true
    t.index ["organization_id", "name"], name: "teams_org_name", unique: true
    t.index ["organization_id"], name: "index_teams_on_organization_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
  end

  add_foreign_key "access_grants", "memberships", column: ["membership_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "access_grants", "scim_directories", column: ["directory_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "access_grants", "teams", column: ["team_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "memberships", "organizations"
  add_foreign_key "memberships", "users"
  add_foreign_key "scim_directories", "organizations", column: ["organization_id", "tenant_key"], primary_key: ["id", "tenant_key"]
  add_foreign_key "scim_group_mappings", "scim_directories", column: ["directory_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "scim_group_mappings", "teams", column: ["team_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "scim_groups", "scim_directories", column: ["tenant_key", "directory_key"], primary_key: ["tenant_key", "directory_key"]
  add_foreign_key "scim_identity_links", "memberships", column: ["membership_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "scim_identity_links", "scim_directories", column: ["directory_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "scim_memberships", "scim_groups", column: ["tenant_key", "directory_key", "group_id"], primary_key: ["tenant_key", "directory_key", "scim_id"]
  add_foreign_key "scim_memberships", "scim_users", column: ["tenant_key", "directory_key", "user_id"], primary_key: ["tenant_key", "directory_key", "scim_id"]
  add_foreign_key "scim_outbox_events", "scim_directories", column: ["directory_id", "organization_id"], primary_key: ["id", "organization_id"]
  add_foreign_key "scim_users", "scim_directories", column: ["tenant_key", "directory_key"], primary_key: ["tenant_key", "directory_key"]
  add_foreign_key "sessions", "users"
  add_foreign_key "teams", "organizations"
end
