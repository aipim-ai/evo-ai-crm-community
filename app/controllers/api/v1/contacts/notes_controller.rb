# History entries of a contact. Each entry belongs to the user who wrote it:
# only its author (or an admin) can edit or delete it, and while the contact
# has assignees only they (and admins) can write (ContactAssignmentGuard).
class Api::V1::Contacts::NotesController < Api::V1::Contacts::BaseController
  include ContactAssignmentGuard

  require_permissions({
    index: 'contacts.read',
    show: 'contacts.read',
    create: 'contacts.update',
    update: 'contacts.update',
    destroy: 'contacts.update'
  })

  before_action :note, except: [:index, :create]
  before_action :ensure_contact_writable!, only: [:create, :update, :destroy]
  before_action :ensure_author!, only: [:update, :destroy]

  def index
    notes = @contact.notes.latest.includes(:user)
    success_response(data: notes.map { |note| note_json(note) })
  end

  def show
    success_response(data: note_json(@note))
  end

  def create
    note = @contact.notes.create!(note_params)
    success_response(data: note_json(note), status: :created)
  end

  def update
    @note.update!(note_params.except(:user_id))
    success_response(data: note_json(@note))
  end

  def destroy
    @note.destroy!
    success_response(data: {}, message: 'Note deleted successfully')
  end

  private

  def note_json(note)
    note.as_json(
      only: %i[id content kind occurred_at created_at updated_at contact_id user_id],
      include: { user: { only: %i[id name email] } }
    )
  end

  # Entries from before authorship was recorded (no user) stay editable.
  def ensure_author!
    user = Current.user
    return if user.nil? || user.administrator? || @note.user_id.nil? || @note.user_id == user.id

    error_response(ApiErrorCodes::FORBIDDEN, 'Only the author can change this entry',
                   details: { reason: 'not_author' }, status: :forbidden)
  end

  def note
    @note ||= @contact.notes.includes(:user).find(params[:id])
  end

  def note_params
    params.require(:note).permit(:content, :kind, :occurred_at).merge({ contact_id: @contact.id, user_id: Current.user.id })
  end
end
