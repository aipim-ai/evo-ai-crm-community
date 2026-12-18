# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Pipelines::CopyOnStageEntry do
  let(:seller) { User.create!(email: 'seller@example.com', name: 'Seller') }
  let(:contact) { Contact.create!(name: 'TESTE', email: 'lead@example.com') }
  let(:source) { Pipeline.create!(name: 'Prospecção', created_by: seller, visibility: :public) }
  let(:destination) { Pipeline.create!(name: 'Projetos', created_by: seller, visibility: :public) }
  let(:initial) { source.pipeline_stages.create!(name: 'Inicial', position: 1) }
  let(:identified) { source.pipeline_stages.create!(name: 'Projeto identificado', position: 2) }
  let(:needs) { destination.pipeline_stages.create!(name: 'Necessidade levantada', position: 1) }
  let(:card) { source.pipeline_items.create!(pipeline_stage: initial, contact: contact, assigned_by: seller, entered_at: Time.current) }

  let(:rule) do
    { 'trigger' => 'stage_entered', 'action' => 'copy_to_pipeline', 'action_value' => "#{destination.id}:#{needs.id}" }
  end

  before { identified.update!(automation_rules: { 'rules' => [rule] }) }

  it 'requires an explicit rule even when the stage names match' do
    identified.update!(automation_rules: {})
    card.move_to_stage(identified)
    expect(destination.pipeline_items).to be_empty
  end

  it 'supports a second destination from a different stage of the same pipeline' do
    card.move_to_stage(identified)
    other = Pipeline.create!(name: 'Operações', created_by: seller, visibility: :public)
    stage = other.pipeline_stages.create!(name: 'Início', position: 1)
    initial.update!(automation_rules: { 'rules' => [rule.merge('action_value' => "#{other.id}:#{stage.id}")] })
    card.move_to_stage(initial)
    expect(PipelineSerializer.linked_cards([card])[card.id].pluck(:pipeline_id)).to contain_exactly(other.id, destination.id)
    expect { card.move_to_stage(identified) }.not_to change(PipelineItem, :count)
  end

  it 'rejects a destination stage belonging to another pipeline' do
    identified.update!(automation_rules: { 'rules' => [rule.merge('action_value' => "#{destination.id}:#{initial.id}")] })
    expect { card.move_to_stage(identified) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(card.reload.pipeline_stage).to eq(initial)
  end

  it 'copies the same edit, links both cards and logs the creation without closing the source' do
    fields = { 'jtf_empresa' => 'TESTE', 'jtf_responsavel' => 'Seller', 'cnpj' => '012345', 'custom' => %w[a b] }
    card.update!(pipeline_stage: identified, custom_fields: fields, notes: 'Observações')
    project = destination.pipeline_items.sole
    expect(card.reload).to have_attributes(pipeline_stage: identified, completed_at: nil)
    expect(project).to have_attributes(pipeline_stage: needs, copy_source_id: card.id, assigned_by: seller,
                                       contact: contact, custom_fields: fields, notes: 'Observações')
    expect(project.stage_movements.sole).to be_automated
    expect(card.stage_movements.find_by!(linked_item_id: project.id).notes).to include('automaticamente')
    expect(PipelineSerializer.linked_cards([card]).dig(card.id, 0, :id)).to eq(project.id)
    expect(PipelineSerializer.linked_cards([project]).dig(project.id, 0, :id)).to eq(card.id)
  end

  it 'keeps the original project and legacy notes even after completion and re-entry' do
    card.stage_movements.first.update!(notes: 'Observações antigas')
    card.move_to_stage(identified)
    project = destination.pipeline_items.sole
    expect(project.notes).to eq('Observações antigas')
    project.update!(completed_at: Time.current)
    card.move_to_stage(initial)
    expect { card.move_to_stage(identified) }.not_to change(PipelineItem, :count)
    expect(destination.pipeline_items.sole).to eq(project)
  end

  it 'copies notes submitted with the move and keeps the automatic audit entry' do
    card.move_to_stage(identified, seller, notes: 'Informação enviada na mudança')
    project = destination.pipeline_items.sole
    expect(project.notes).to eq('Informação enviada na mudança')
    expect(card.stage_movements.find_by!(linked_item_id: project.id).notes).to include('automaticamente')
    expect(project.stage_movements.sole.notes).to include(card.id)
  end

  it 'does not trigger on creation or another stage' do
    item = source.pipeline_items.create!(pipeline_stage: identified, contact: contact, entered_at: Time.current)
    item.move_to_stage(initial)
    expect(destination.pipeline_items).to be_empty
  end

  it 'rolls back instead of linking a different active deal for the same contact' do
    existing = destination.pipeline_items.create!(pipeline_stage: needs, contact: contact, entered_at: Time.current)
    expect { card.move_to_stage(identified) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(card.reload.pipeline_stage).to eq(initial)
    expect(existing.reload.copy_source_id).to be_nil
  end

  it 'enforces uniqueness in the database independently of active-card validation' do
    card.move_to_stage(identified)
    copy = destination.pipeline_items.sole
    duplicate = copy.attributes.except('id').merge('completed_at' => Time.current)
    expect do
      PipelineItem.transaction(requires_new: true) { PipelineItem.insert_all!([duplicate]) }
    end.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'rolls back if the target is archived and names the rule that blocked the move' do
    destination.update!(is_active: false)
    expect { card.move_to_stage(identified) }
      .to raise_error(ActiveRecord::RecordInvalid, /Projeto identificado.*Projetos.*arquivado/)
    expect(card.reload.pipeline_stage).to eq(initial)
  end

  it 'rolls back if the seller cannot write to the target and says so' do
    allow_any_instance_of(PipelinePolicy).to receive(:update_items?).and_return(false)
    Current.user = seller
    expect { card.move_to_stage(identified) }
      .to raise_error(ActiveRecord::RecordInvalid, /Projetos.*permissão de escrita/)
    expect(card.reload.pipeline_stage).to eq(initial)
  ensure
    Current.reset
  end
end
