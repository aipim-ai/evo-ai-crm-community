# frozen_string_literal: true

# Writes to a contact's history and costs belong to the agents the contact is
# assigned to. A contact with no assignees stays open to anyone who can update
# contacts; once it has assignees, only they and admins can write.
module ContactAssignmentGuard
  extend ActiveSupport::Concern

  private

  # No user means a service token (automations, integrations): not an agent,
  # so the assignment does not apply.
  def contact_writable_by?(contact, user)
    return true if user.nil? || user.administrator?

    assignee_ids = contact.contact_assignees.pluck(:user_id)
    assignee_ids.empty? || assignee_ids.include?(user.id)
  end

  def ensure_contact_writable!
    return if contact_writable_by?(@contact, Current.user)

    error_response(
      ApiErrorCodes::FORBIDDEN,
      'This contact is assigned to other agents',
      details: { reason: 'not_assigned' },
      status: :forbidden
    )
  end
end
