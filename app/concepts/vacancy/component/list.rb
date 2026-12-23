class Vacancy::Component::List < ApplyMate::Component::Base
  # Look of what is about to be replaced while the search frame loads (aria-busy).
  STALE = 'transition-opacity duration-300 group-aria-busy/search:opacity-40 group-aria-busy/search:delay-150'

  GRID = 'grid grid-cols-1 gap-6 sm:grid-cols-2 lg:grid-cols-3'
  LOADING_LAYER = 'pointer-events-none invisible opacity-0 transition-all duration-300 ' \
                  'group-aria-busy/search:visible group-aria-busy/search:opacity-100 group-aria-busy/search:delay-150'

  def initialize(vacancies:, search_params: {})
    @vacancies = vacancies
    @search_params = search_params
  end

  private

  # One per card on screen, so the layer covers the grid exactly.
  def skeletons
    safe_join([ render(Vacancy::Component::CardSkeleton.new) ] * @vacancies.size)
  end

  def paginate?
    @vacancies.respond_to?(:total_pages) && pager_pages.total_pages > 1
  end

  # Built from the state on screen, not from the request: a posted search has no query to copy.
  def page_url(page)
    helpers.vacancies_path(**@search_params, page:)
  end

  # What the pager links to: the vacancies' pages up to the deepest one Elasticsearch can
  # serve (Search.reachable_total_pages) — a link past it would only land on that page again.
  def pager_pages
    @pager_pages ||= begin
      reachable = Vacancy::Operation::Search.reachable_total_pages(@vacancies)
      if reachable == @vacancies.total_pages
        @vacancies
      else
        WillPaginate::Collection.new(@vacancies.current_page, @vacancies.per_page, reachable * @vacancies.per_page)
      end
    end
  end
end
