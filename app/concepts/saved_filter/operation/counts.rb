# frozen_string_literal: true

# How many vacancies match each preset right now (result model:
# { saved_filter.id => count }), for the badges in the pills row.
#
# One ES msearch covers all presets. Counts move only when a sync run changes
# the vacancies or a preset is edited, so they are kept in Vacancy::BankCache
# (a sync expires it) under the presets' cache versions (updated_at — an edit
# makes a new key). An ES failure yields an empty model, which is not cached —
# pills render without numbers instead of breaking the page.
class SavedFilter::Operation::Counts < ApplyMate::Operation::Base
  CountFailedError = Class.new(StandardError)

  def perform!(saved_filters:, **)
    skip_authorize

    @saved_filters = saved_filters.to_a
    self.model = counts
  end

  private

  def counts
    return {} if @saved_filters.empty?

    Vacancy::BankCache.fetch('saved_filter_counts', *@saved_filters.map(&:cache_key_with_version)) { fetch_counts }
  rescue StandardError => e
    Rails.logger.error("SavedFilter::Operation::Counts failed: #{e.class}: #{e.message}")
    {}
  end

  def fetch_counts
    responses = Elasticsearch::Model.client.msearch(body: msearch_body)['responses']

    @saved_filters.zip(responses).filter_map { |filter, response|
      [ filter.id, response.dig('hits', 'total', 'value').to_i ] if counted?(response)
    }.to_h
  end

  # msearch answers 200 even when one of its searches failed. A preset Elasticsearch refuses
  # (400: too many clauses) will be refused every time, so only its own pill goes without a
  # number; any other failure is temporary and must not be cached.
  def counted?(response)
    return true unless response['error']
    return false if response['status'] == 400

    raise CountFailedError, response['error'].to_json.first(500)
  end

  def msearch_body
    @saved_filters.flat_map { |filter| [ { index: Vacancy.index_name }, count_body(filter) ] }
  end

  def count_body(filter)
    query = run_operation(Vacancy::Operation::BuildSearchQuery,
                          { include_tags: filter.include_tags,
                            include_ops:  filter.include_ops,
                            exclude_tags: filter.exclude_tags }).model

    { query:, size: 0, track_total_hits: true }
  end
end
