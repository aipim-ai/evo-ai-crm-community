# frozen_string_literal: true

class LinkPipelineCopies < ActiveRecord::Migration[7.1]
  def change
    add_reference :pipeline_items, :copy_source, type: :uuid, index: false,
                  foreign_key: { to_table: :pipeline_items, on_delete: :nullify }
    # Keep the original destination even if the copy is subsequently moved elsewhere.
    add_column :pipeline_items, :copy_destination_id, :uuid
    add_index :pipeline_items, [:copy_source_id, :copy_destination_id], unique: true,
              where: 'copy_source_id IS NOT NULL', name: 'idx_pipeline_item_copy_destination'
    add_column :pipeline_items, :notes, :text
    add_column :stage_movements, :linked_item_id, :uuid
  end
end
