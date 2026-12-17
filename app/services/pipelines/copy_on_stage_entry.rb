# frozen_string_literal: true

module Pipelines
  class CopyOnStageEntry
    TRIGGER = 'stage_entered'
    ACTION = 'copy_to_pipeline'

    def self.destination(value, source_pipeline_id)
      pipeline_id, stage_id, extra = value.to_s.split(':', -1)
      return if extra || pipeline_id.blank? || stage_id.blank? || pipeline_id == source_pipeline_id

      Pipeline.active.find_by(id: pipeline_id)&.pipeline_stages&.find_by(id: stage_id)
    end

    def initialize(source)
      @source = source
    end

    # The UPDATE holds the source row lock until the copy and both movements commit.
    def perform
      rules = @source.pipeline_stage.automation_rules&.dig('rules')
      rule = Array(rules).find { |r| r.is_a?(Hash) && r['trigger'] == TRIGGER && r['action'] == ACTION }
      return unless rule
      return if @source.saved_change_to_pipeline_id? || @source.completed? || !@source.pipeline.is_active
      return if @source.pipeline_stage.pipeline_id != @source.pipeline_id

      target_id = rule['action_value'].to_s.split(':').first
      return if PipelineItem.exists?(copy_source_id: @source.id, copy_destination_id: target_id)

      stage = self.class.destination(rule['action_value'], @source.pipeline_id)
      reason = blocked_reason(stage, target_id)
      if reason
        @source.errors.add(:base, "A etapa \"#{@source.pipeline_stage.name}\" cria uma cópia do card em #{reason}. " \
                                  'Ajuste a regra de cópia da etapa ou peça acesso ao pipeline de destino.')
        raise ActiveRecord::RecordInvalid, @source
      end

      copy_to(stage)
    end

    private

    # Says which part of the copy rule blocked the move, so the seller is not left with a bare 422.
    def blocked_reason(stage, target_id)
      if stage.nil? || stage.pipeline_id == @source.pipeline_id
        pipeline = Pipeline.find_by(id: target_id)
        return "\"#{pipeline.name}\", mas esse pipeline está arquivado" if pipeline && !pipeline.is_active

        return 'uma etapa de destino que não existe mais'
      end
      return if writable?(stage.pipeline)

      "\"#{stage.pipeline.name}\", mas você não tem permissão de escrita nesse pipeline"
    end

    def writable?(pipeline)
      return true unless Current.user

      PipelinePolicy.new({ user: Current.user }, pipeline).update_items?
    end

    def copy_to(stage)
      copy = stage.pipeline.pipeline_items.create!(
        pipeline_stage: stage, copy_source_id: @source.id, copy_destination_id: stage.pipeline_id, entered_at: Time.current,
        contact_id: @source.contact_id, conversation_id: @source.conversation_id,
        assigned_by_id: @source.assigned_by_id, custom_fields: copied_fields, notes: source_notes
      )
      @source.pipeline_item_products.each do |line|
        line.dup.update!(pipeline_item: copy)
      end
      copy
    end

    def copied_fields
      fields = (@source.custom_fields || {}).deep_dup
      # Catalog IDs are pipeline-specific. PipelineItem resolves names on save.
      fields['services']&.each { |service| service.delete('service_definition_id') }
      fields
    end

    def source_notes
      return @source.notes unless @source.notes.nil?

      # Older cards stored observations only on movements.
      @source.stage_movements.where(linked_item_id: nil).where.not(notes: [nil, '', 'Lead added to pipeline', 'Conversation added to pipeline'])
             .order(created_at: :desc).pick(:notes)
    end
  end
end
