# frozen_string_literal: true

# The day's contact updates across the team: every history entry written that
# day, newest first, with its contact and author. Account owners only — it is
# how they follow what each agent did with their contacts.
#
# GET /contacts/updates?date=YYYY-MM-DD&timezone=America/Sao_Paulo
# `date` defaults to today and `timezone` (IANA) decides where the day starts.
class Api::V1::ContactUpdatesController < Api::V1::BaseController
  LIMIT = 500

  require_permissions({ index: 'contacts.read' })

  before_action :ensure_account_owner!

  def index
    zone = ActiveSupport::TimeZone[params[:timezone].to_s] || Time.zone
    day = parse_day(zone)
    return if performed?

    range = zone.local(day.year, day.month, day.day).all_day
    scope = Note.where(created_at: range)
    total = scope.count
    notes = scope.order(created_at: :desc).limit(LIMIT).includes(:user, contact: { avatar_attachment: :blob }).to_a

    success_response(
      data: notes.map { |note| update_json(note) },
      meta: {
        date: day.iso8601,
        total: total,
        truncated: total > LIMIT,
        contacts_count: scope.distinct.count(:contact_id),
        users: user_counts(scope)
      },
      message: 'Contact updates retrieved successfully'
    )
  end

  private

  def ensure_account_owner!
    return if Current.user&.account_owner?

    error_response(ApiErrorCodes::FORBIDDEN, 'Only account owners can see the team updates', status: :forbidden)
  end

  def parse_day(zone)
    return zone.today if params[:date].blank?

    Date.iso8601(params[:date].to_s)
  rescue Date::Error
    error_response(ApiErrorCodes::INVALID_PARAMETER, 'date must be YYYY-MM-DD', status: :bad_request)
  end

  # Entries per author, busiest first; entries with no author come last.
  def user_counts(scope)
    counts = scope.group(:user_id).count
    users = User.where(id: counts.keys.compact).index_by(&:id)
    counts.map do |user_id, count|
      user = users[user_id]
      { id: user_id, name: user&.available_name, avatar_url: user&.avatar_url.presence, count: count }
    end.sort_by { |row| [row[:id].nil? ? 1 : 0, -row[:count], row[:name].to_s] }
  end

  def update_json(note)
    {
      id: note.id,
      content: note.content,
      kind: note.kind,
      occurred_at: note.occurred_at.iso8601,
      created_at: note.created_at.iso8601,
      updated_at: note.updated_at.iso8601,
      contact: {
        id: note.contact.id,
        name: note.contact.name,
        type: note.contact.type,
        thumbnail: note.contact.avatar_url.presence
      },
      user: note.user && { id: note.user.id, name: note.user.available_name, avatar_url: note.user.avatar_url.presence }
    }
  end
end
