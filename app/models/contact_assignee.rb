# frozen_string_literal: true

# == Schema Information
#
# Table name: contact_assignees
#
#  id             :uuid             not null, primary key
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  assigned_by_id :uuid
#  contact_id     :uuid             not null
#  user_id        :uuid             not null
#
# Indexes
#
#  index_contact_assignees_on_contact_id_and_user_id  (contact_id,user_id) UNIQUE
#  index_contact_assignees_on_user_id                 (user_id)
#
# An agent responsible for a contact. While a contact has any assignee, only
# its assignees and admins can write the contact's history and costs.
class ContactAssignee < ApplicationRecord
  belongs_to :contact
  belongs_to :user
  belongs_to :assigned_by, class_name: 'User', optional: true

  validates :user_id, uniqueness: { scope: :contact_id }
end
