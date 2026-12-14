# frozen_string_literal: true

class AddScimMutationJournal < ActiveRecord::Migration[8.1]
  def change
    create_table :scim_audit_events do |t|
      t.string :event_id, null: false
      t.jsonb :payload, null: false
      t.datetime :created_at, null: false
      t.index :event_id, unique: true
    end

    create_table :scim_outbox_events do |t|
      t.string :event_id, null: false
      t.bigint :directory_id, null: false
      t.bigint :organization_id, null: false
      t.string :resource_type, null: false
      t.string :scim_id, null: false, collation: "C"
      t.string :operation, null: false
      t.datetime :created_at, null: false
      t.datetime :processed_at
      t.index :event_id, unique: true
      t.index %i[directory_id processed_at id], name: "scim_outbox_directory_pending"
    end

    add_foreign_key :scim_outbox_events, :scim_directories,
      column: %i[directory_id organization_id], primary_key: %i[id organization_id]
  end
end
