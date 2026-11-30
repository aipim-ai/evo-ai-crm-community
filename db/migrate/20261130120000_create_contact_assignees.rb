# frozen_string_literal: true

# The agents a contact is assigned to. While a contact has assignees, only
# they (and admins) can write its history, so one owner works each contact.
class CreateContactAssignees < ActiveRecord::Migration[7.1]
  def change
    create_table :contact_assignees, id: :uuid do |t|
      t.references :contact, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: true
      t.references :assigned_by, type: :uuid, null: true, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.timestamps
    end
    add_index :contact_assignees, [:contact_id, :user_id], unique: true
    # The day's updates feed reads notes by creation time across contacts.
    add_index :notes, :created_at
  end
end
