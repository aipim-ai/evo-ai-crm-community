# frozen_string_literal: true

# The agents responsible for a contact. Anyone who can read the contact sees
# them; only admins change the list. The response also tells the viewer
# whether they can write the contact's history and manage its assignees.
class Api::V1::Contacts::AssigneesController < Api::V1::Contacts::BaseController
  include ContactAssignmentGuard

  require_permissions({
    show: 'contacts.read',
    update: 'contacts.update'
  })

  before_action :ensure_admin!, only: :update

  def show
    success_response(data: assignees_json, message: 'Contact assignees retrieved successfully')
  end

  # PUT { user_ids: [...] } replaces the list; an empty list opens the contact
  # to every agent again.
  def update
    ids = Array(params[:user_ids]).compact_blank.map(&:to_s).uniq
    users = User.where(id: ids).to_a
    if users.size != ids.size
      return error_response(ApiErrorCodes::VALIDATION_ERROR, 'Unknown user',
                            details: { user_ids: ids - users.map(&:id) }, status: :unprocessable_entity)
    end

    ContactAssignee.transaction do
      @contact.contact_assignees.where.not(user_id: ids).delete_all
      (ids - @contact.contact_assignees.pluck(:user_id)).each do |user_id|
        @contact.contact_assignees.create!(user_id: user_id, assigned_by_id: Current.user&.id)
      end
    end
    success_response(data: assignees_json, message: 'Contact assignees updated successfully')
  end

  private

  def ensure_admin!
    return if Current.user.nil? || Current.user.administrator?

    error_response(ApiErrorCodes::FORBIDDEN, 'Only admins can assign contacts', status: :forbidden)
  end

  def assignees_json
    rows = @contact.contact_assignees.reload.includes(:user).order(:created_at)
    {
      assignees: rows.map do |row|
        { id: row.user.id, name: row.user.available_name, email: row.user.email, avatar_url: row.user.avatar_url.presence,
          assigned_at: row.created_at.iso8601 }
      end,
      can_write: contact_writable_by?(@contact, Current.user),
      can_manage: Current.user.nil? || Current.user.administrator?
    }
  end
end
