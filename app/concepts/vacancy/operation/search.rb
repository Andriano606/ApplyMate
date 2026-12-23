# frozen_string_literal: true

# Runs the vacancy search built by Vacancy::Operation::BuildSearchQuery (see it
# for the include/exclude tags and ops semantics) and returns a WillPaginate
# collection, newest-first by default.
#
# The ids and the total Elasticsearch answers with are kept in Vacancy::BankCache under the
# whole search body; the vacancies themselves are read from the database every time, so a
# deleted one never shows up.
#
# The keyword options are not taken from request params on purpose — only
# trusted callers (the MCP search tool) set them:
#   per_page       — page size, clamped to 1..MAX_PER_PAGE
#   sort           — 'newest' (default) or 'relevance' (ES score, newest on ties)
#   must_tags / source_ids — passed through to BuildSearchQuery
class Vacancy::Operation::Search < ApplyMate::Operation::Base
  MAX_PER_PAGE = 100
  SORTS = {
    'newest'    => [ { vacancy_id: { order: 'desc' } } ],
    'relevance' => [ '_score', { vacancy_id: { order: 'desc' } } ]
  }.freeze

  # Deepest page Elasticsearch can serve at this page size (from + size must stay
  # inside the index's max_result_window). The collection keeps the real total —
  # the web shows it — so paginating callers must stop here themselves.
  def self.last_reachable_page(per_page)
    Vacancy::MAX_RESULT_WINDOW / per_page
  end

  # The pages a pager may offer for a collection this operation returned: its total_pages,
  # cut at last_reachable_page — the deeper ones cannot be served.
  def self.reachable_total_pages(collection)
    [ collection.total_pages, last_reachable_page(collection.per_page) ].min
  end

  def perform!(params:, current_user:, per_page: WillPaginate.per_page, sort: 'newest',
               must_tags: nil, source_ids: nil, **)
    authorize! Vacancy.new, :index?

    query = run_operation(Vacancy::Operation::BuildSearchQuery,
                          { include_tags: params[:include_tags],
                            include_ops:  params[:include_ops],
                            exclude_tags: params[:exclude_tags],
                            must_tags:,
                            source_ids: }).model
    per_page = per_page.to_i.clamp(1, MAX_PER_PAGE)
    page     = params[:page].to_i.clamp(1, self.class.last_reachable_page(per_page))

    ids, total = hits(search_body(query, page, per_page, SORTS.fetch(sort.to_s, SORTS['newest'])))
    by_id = Vacancy.includes(:source).where(id: ids).index_by(&:id)

    self.model = WillPaginate::Collection.create(page, per_page, total) do |pager|
      pager.replace(ids.filter_map { |id| by_id[id] })
    end
  end

  private

  def hits(body)
    Vacancy::BankCache.fetch('search', Digest::SHA256.hexdigest(body.to_json)) do
      raw = Vacancy.search(body).response
      [ raw['hits']['hits'].map { |h| h['_id'].to_i }, raw.dig('hits', 'total', 'value').to_i ]
    end
  end

  def search_body(query, page, per_page, sort)
    {
      query:            query,
      sort:             sort,
      from:             (page - 1) * per_page,
      size:             per_page,
      track_total_hits: true
    }
  end
end
