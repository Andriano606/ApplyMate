class Vacancy::Component::List < ApplyMate::Component::Base
  def initialize(vacancies:, search_params: {})
    @vacancies = vacancies
    @search_params = search_params
  end

  private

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
