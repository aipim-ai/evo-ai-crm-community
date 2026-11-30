# frozen_string_literal: true

require 'rails_helper'

# Contact assignees, who may write a contact's history, and the account
# owner's feed of the day's updates across the team.
RSpec.describe 'Contact assignees and the updates feed', type: :request do
  let(:owner) { User.create!(name: 'Owner', email: "owner-#{SecureRandom.hex(4)}@example.com") }
  let(:agent) { User.create!(name: 'Ana Agent', email: "ana-#{SecureRandom.hex(4)}@example.com") }
  let(:other_agent) { User.create!(name: 'Beto Agent', email: "beto-#{SecureRandom.hex(4)}@example.com") }
  let(:contact) { Contact.create!(name: 'Laboratório Aurora') }
  let(:assignees_url) { "/api/v1/contacts/#{contact.id}/assignees" }
  let(:notes_url) { "/api/v1/contacts/#{contact.id}/notes" }

  let(:signed_in) { { user: owner, role: 'account_owner' } }

  before do
    session = signed_in
    allow_any_instance_of(Api::BaseController).to receive(:authenticate_request!) do
      Current.user = session[:user]
      Current.evo_role_key = session[:role]
      Current.evo_permission_cache ||= {}
    end
    allow_any_instance_of(EvoAuthService).to receive(:check_user_permission).and_return(true)
  end

  after { Current.reset }

  def sign_in(user, role)
    signed_in.merge!(user: user, role: role)
  end

  def json_response
    response.parsed_body
  end

  describe 'assignees' do
    it 'starts empty and open to every agent' do
      sign_in(agent, 'agent')
      get assignees_url

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to include('assignees' => [], 'can_write' => true, 'can_manage' => false)
    end

    it 'lets an admin replace the list' do
      put assignees_url, params: { user_ids: [agent.id, other_agent.id] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(json_response.dig('data', 'assignees').pluck('id')).to contain_exactly(agent.id, other_agent.id)
      expect(contact.contact_assignees.pluck(:assigned_by_id).uniq).to eq([owner.id])

      put assignees_url, params: { user_ids: [other_agent.id] }, as: :json
      expect(contact.assignees.reload).to contain_exactly(other_agent)

      put assignees_url, params: { user_ids: [] }, as: :json
      expect(contact.assignees.reload).to be_empty
    end

    it 'rejects unknown users without changing the list' do
      put assignees_url, params: { user_ids: [agent.id, SecureRandom.uuid] }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(contact.assignees.reload).to be_empty
    end

    it 'does not let an agent assign' do
      sign_in(agent, 'agent')
      put assignees_url, params: { user_ids: [agent.id] }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(contact.assignees.reload).to be_empty
    end
  end

  describe 'writing the history of an assigned contact' do
    before { ContactAssignee.create!(contact: contact, user: agent) }

    it 'accepts entries from an assignee, tied to them' do
      sign_in(agent, 'agent')
      post notes_url, params: { content: 'Ligação', kind: 'call' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response.dig('data', 'user_id')).to eq(agent.id)
    end

    it 'refuses entries and costs from an agent who is not assigned' do
      sign_in(other_agent, 'agent')
      get assignees_url
      expect(json_response.dig('data', 'can_write')).to be(false)

      post notes_url, params: { content: 'Ligação', kind: 'call' }, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json_response.dig('error', 'details', 'reason')).to eq('not_assigned')

      post "/api/v1/contacts/#{contact.id}/costs",
           params: { sent_on: Date.current.iso8601, product_code: 'BD 1', package_size: 1, unit_price: 1 }, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(contact.notes.count + contact.costs.count).to eq(0)
    end

    it 'lets admins write anyway' do
      sign_in(other_agent, 'administrator')
      post notes_url, params: { content: 'Ajuste do gestor' }, as: :json

      expect(response).to have_http_status(:created)
    end
  end

  describe 'entry authorship' do
    let!(:note) { Note.create!(contact: contact, user: agent, content: 'Ligação de alinhamento', kind: :call) }

    it 'lets the author edit without changing who wrote it' do
      sign_in(agent, 'agent')
      patch "#{notes_url}/#{note.id}", params: { content: 'Ligação de alinhamento (editada)' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(note.reload.user_id).to eq(agent.id)
    end

    it 'does not let another agent edit or delete it' do
      sign_in(other_agent, 'agent')
      patch "#{notes_url}/#{note.id}", params: { content: 'outra coisa' }, as: :json
      expect(response).to have_http_status(:forbidden)

      delete "#{notes_url}/#{note.id}", as: :json
      expect(response).to have_http_status(:forbidden)
      expect(note.reload.content).to eq('Ligação de alinhamento')
    end

    it 'keeps the author when an admin edits' do
      patch "#{notes_url}/#{note.id}", params: { content: 'corrigida' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(note.reload.user_id).to eq(agent.id)
    end
  end

  describe 'GET /contacts/updates' do
    let(:zone) { ActiveSupport::TimeZone['America/Sao_Paulo'] }
    let(:day) { Date.new(2026, 11, 27) }

    def note_at(time, user:, target: contact, kind: :call)
      Note.create!(contact: target, user: user, content: "#{kind} #{time}", kind: kind).tap do |note|
        note.update_columns(created_at: time) # rubocop:disable Rails/SkipsModelValidations
      end
    end

    it "lists the day's entries in the viewer's timezone, newest first, with contact and author" do
      other = Contact.create!(name: 'Mercado Sol')
      late = note_at(zone.local(2026, 11, 27, 23, 30), user: agent)
      early = note_at(zone.local(2026, 11, 27, 8, 0), user: other_agent, target: other, kind: :meeting)
      note_at(zone.local(2026, 11, 28, 0, 30), user: agent)
      note_at(zone.local(2026, 11, 26, 23, 59), user: agent)

      get '/api/v1/contacts/updates', params: { date: day.iso8601, timezone: 'America/Sao_Paulo' }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([late.id, early.id])
      expect(json_response['data'].first).to include(
        'kind' => 'call',
        'contact' => include('id' => contact.id, 'name' => 'Laboratório Aurora'),
        'user' => include('id' => agent.id, 'name' => 'Ana Agent')
      )
      expect(json_response['meta']).to include('date' => '2026-11-27', 'total' => 2, 'contacts_count' => 2)
      expect(json_response.dig('meta', 'users').pluck('id', 'count')).to contain_exactly([agent.id, 1], [other_agent.id, 1])
    end

    it 'is for account owners only' do
      sign_in(agent, 'administrator')
      get '/api/v1/contacts/updates'

      expect(response).to have_http_status(:forbidden)
    end

    it 'rejects a malformed date' do
      get '/api/v1/contacts/updates', params: { date: '27/11/2026' }

      expect(response).to have_http_status(:bad_request)
    end
  end
end
