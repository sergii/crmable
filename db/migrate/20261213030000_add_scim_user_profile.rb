class AddScimUserProfile < ActiveRecord::Migration[8.1]
  def change
    add_column :scim_users, :external_id, :string, collation: "C"
    add_column :scim_users, :scim_profile, :json, null: false, default: {}
    add_index :scim_users, %i[tenant_key directory_key external_id], name: "scim_users_scope_external_id"
  end
end
