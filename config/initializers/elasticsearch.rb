# frozen_string_literal: true

Elasticsearch::Model.client = Elasticsearch::Client.new(
  url: ENV.fetch('ELASTICSEARCH_URL', 'http://localhost:9200')
)

# This runs in every web/worker boot, and kamal-proxy gives a new web container
# only 30s to answer /up — so it must never wait on Elasticsearch for long.
# Mapping changes are cluster-state updates: on a healthy node they take
# milliseconds, but a stuck master queues them until its own 30s timeout, which
# is exactly how a deploy once failed. Hence: read first, write only when a field
# is missing or differs from the model, and cap the write at MAPPING_UPDATE_TIMEOUT.
MAPPING_UPDATE_TIMEOUT = '5s'

Rails.application.config.after_initialize do
  [ Vacancy ].each do |model|
    es = model.__elasticsearch__

    if es.index_exists?
      # Puts fields introduced after the index was created, and changes to the updatable
      # parameters of existing ones. Changing a field's type is rejected by Elasticsearch
      # (logged below) and removing a field or subfield is a silent no-op — both need
      # `bin/rails elasticsearch:rebuild_vacancies` (Vacancy::Operation::RebuildSearchIndex).
      live    = es.client.indices.get_mapping(index: model.index_name).values.first
                  .dig('mappings', 'properties') || {}
      changed = model.mappings.to_hash[:properties].as_json.reject { |name, field| live[name] == field }.keys

      if changed.any?
        es.client.indices.put_mapping(index: model.index_name, body: model.mappings.to_hash,
                                      master_timeout: MAPPING_UPDATE_TIMEOUT, timeout: MAPPING_UPDATE_TIMEOUT)
        Rails.logger.info "Elasticsearch mapping for #{model} gained or changed: #{changed.join(', ')}"
      end
    else
      es.create_index!
    end
  rescue => e
    # Not fatal (the app still serves pages without search), but loud: without the
    # mapping, filters on newly added fields (source_id) silently match nothing.
    Rails.logger.error "Elasticsearch index setup failed for #{model}: #{e.message}"
  end
end
