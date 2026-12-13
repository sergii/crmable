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

ActiveRecord::Schema[8.1].define(version: 2026_12_13_030000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "scim_directories", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.index ["tenant_key", "directory_key"], name: "scim_directory_scope", unique: true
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

  create_table "scim_memberships", force: :cascade do |t|
    t.string "tenant_key", null: false, collation: "C"
    t.string "directory_key", null: false, collation: "C"
    t.string "group_id", null: false, collation: "C"
    t.string "user_id", null: false, collation: "C"
    t.index ["tenant_key", "directory_key", "group_id", "user_id"], name: "scim_membership_scope_group_user", unique: true
    t.index ["tenant_key", "directory_key", "user_id", "group_id"], name: "scim_membership_scope_user_group"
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

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
  end

  add_foreign_key "scim_groups", "scim_directories", column: ["tenant_key", "directory_key"], primary_key: ["tenant_key", "directory_key"]
  add_foreign_key "scim_memberships", "scim_groups", column: ["tenant_key", "directory_key", "group_id"], primary_key: ["tenant_key", "directory_key", "scim_id"]
  add_foreign_key "scim_memberships", "scim_users", column: ["tenant_key", "directory_key", "user_id"], primary_key: ["tenant_key", "directory_key", "scim_id"]
  add_foreign_key "scim_users", "scim_directories", column: ["tenant_key", "directory_key"], primary_key: ["tenant_key", "directory_key"]
  add_foreign_key "sessions", "users"
end
