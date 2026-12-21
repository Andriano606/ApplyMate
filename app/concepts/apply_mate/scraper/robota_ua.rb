# frozen_string_literal: true

# robota.ua, read through the GraphQL API its own site uses (dracula.robota.ua — behind the
# same Cloudflare as the site, which curl-impersonate passes).
#
# The search answers at most PER_PAGE vacancies per page — each with its full description, so
# there is no detail pass — and fails from offset 80 000 on, while the board holds ~100 000. So
# the search is walked branch by branch (industry: every vacancy has exactly one, ~40 in all,
# the largest ≈19 000): at the start of a run #list_pages reads the live per-branch counts
# (one facets request) and turns them into one page key per search page ("<branch id>:<page>");
# #fetch_listing reads one of them. Branches split the vacancies without overlap — unlike
# cities and regions, whose filters add the ~14 000 "published in every city" vacancies to
# each of them.
class ApplyMate::Scraper::RobotaUa < ApplyMate::Scraper::Base
  GRAPHQL_URL = 'https://dracula.robota.ua/graphql'
  VACANCY_URL = 'https://robota.ua/company%<company>d/vacancy%<id>d'
  LISTING_URL = 'https://robota.ua/zapros/ukraine'
  PER_PAGE    = 100 # the API's largest page: a bigger `count` still answers 100

  # The search fails ("all shards failed") from offset 80 000 on, so no branch is read past it.
  MAX_BRANCH_PAGES = 80_000 / PER_PAGE

  # Branches gain vacancies during a run (and new ones push older ones down the date-sorted
  # pages), so each branch is read a little past its count: +5 % and +5 vacancies. The spare
  # pages come back empty — just empty.
  COUNT_SPARE_SHARE = 0.05
  COUNT_SPARE_MIN   = 5
  # Bound on the page keys #list_pages may return in one run — one key per branch search page,
  # ≈1030 for ≈100 000 vacancies. More fails the source (SyncVacancies::TooManyPagesError).
  MAX_PAGES = 3000

  # Every vacancy, as the site's own search sends it: the non-null switches all off, military
  # vacancies included.
  FILTER = {
    showWithoutSalary: true, showAgencies: true, militaryVacancyDisplayMode: 'INCLUDED',
    showOnlyNoCvApplyVacancies: false, showOnlyWithoutExperience: false, showOnlySpecialNeeds: false,
    showOnlyNotViewed: false, isReservation: false, isForVeterans: false, isOfficeWithGenerator: false,
    isOfficeWithShelter: false, scheduleIds: [], branchIds: [], rubrics: [], metroBranches: [],
    clusterKeywords: [], companyIds: []
  }.freeze

  FACETS_QUERY = <<~GRAPHQL.squish
    query($filter: PublishedVacanciesFilterInput!) {
      publishedVacanciesFacets(filter: $filter) { branchesFacets { count branch { id } } }
    }
  GRAPHQL

  SEARCH_QUERY = <<~GRAPHQL.squish
    query($filter: PublishedVacanciesFilterInput!, $pagination: PublishedVacanciesPaginationInput!) {
      publishedVacancies(filter: $filter, pagination: $pagination, sort: BY_DATE) {
        totalCount
        items {
          id title fullDescription city { ua } company { id name logoUrl }
          salary { amount amountFrom amountTo comment } address { name }
        }
      }
    }
  GRAPHQL

  def self.listing_url(_source)
    LISTING_URL
  end

  def self.proxy_site
    'robota'
  end

  def self.lists_pages?
    true
  end

  def self.max_pages
    MAX_PAGES
  end

  def initialize(source, client)
    @source = source
    @client = client
  end

  # "<branch id>:<page>" keys for every branch with vacancies. An answer without such branches
  # is a block page — the real facets always have them.
  def list_pages
    facets = graphql(FACETS_QUERY, filter: FILTER).dig('publishedVacanciesFacets', 'branchesFacets')
    raise DeadProxyError, 'not a facets result (proxy blocked)' unless facets.is_a?(Array)

    keys = facets.flat_map do |facet|
      count = facet['count'].to_i
      next [] unless count.positive?

      Array.new(branch_pages(count)) { |page| "#{facet.dig('branch', 'id')}:#{page}" }
    end
    raise DeadProxyError, 'no branches with vacancies (proxy blocked)' if keys.empty?

    keys
  end

  # `page` is a "<branch id>:<page>" key from #list_pages.
  def fetch_listing(page:)
    branch, number = page.split(':').map { |part| Integer(part) }
    result = graphql(SEARCH_QUERY, filter: FILTER.merge(branchIds: [ branch.to_s ]),
                                   pagination: { page: number, count: PER_PAGE })['publishedVacancies']
    raise DeadProxyError, 'not a search result (proxy blocked)' unless result.is_a?(Hash) && result['items'].is_a?(Array)

    if result['items'].empty?
      # The search counts the branch's vacancies in the same answer: an empty page that count
      # says has vacancies is a throttled proxy — taking it as empty would delete them as stale.
      raise DeadProxyError, 'empty page inside the result (proxy rate-limited)' if result['totalCount'].to_i > number * PER_PAGE

      return
    end

    result['items'].map { |item| extract_job_data(item) }
  end

  private

  def branch_pages(count)
    expected = (count * (1 + COUNT_SPARE_SHARE)).ceil + COUNT_SPARE_MIN
    [ (expected.to_f / PER_PAGE).ceil, MAX_BRANCH_PAGES ].min
  end

  # The `data` of a GraphQL answer. A blocked proxy answers HTML (captcha, error page) where the
  # API answers JSON; an answer without `data` is no result either.
  def graphql(query, **variables)
    response = via_proxy do
      @client.post(GRAPHQL_URL, body: { query:, variables: }.to_json, headers: { 'Content-Type' => 'application/json' })
    end
    data = JSON.parse(response.body.to_s)['data']
    raise DeadProxyError, "no data in the answer (HTTP #{response.status})" unless data.is_a?(Hash)

    data
  rescue JSON::ParserError, TypeError
    raise DeadProxyError, 'non-JSON response (proxy blocked)'
  end

  # An anonymous employer has no company: it is linked under company 0, like the site does.
  def extract_job_data(item)
    company          = item['company'] || {}
    description_html = description_html(item)

    ApplyMate::Operation::Struct.new(
      source_id:        @source.id,
      title:            item['title'].to_s.squish,
      url:              format(VACANCY_URL, company: company['id'].to_i, id: item['id'].to_i),
      description:      self.class.to_plain_text(description_html),
      description_html:,
      company_name:     company['name'].to_s.squish.presence,
      company_icon_url: company['logoUrl'].presence,
      external_id:      item['id'].to_s
    )
  end

  # The API's markup opens with an empty <head>; it is dropped. Salary, city and address live
  # in their own fields — prepended as one line so they show in the preview and stay searchable.
  def description_html(item)
    body = Nokogiri::HTML::DocumentFragment.parse(item['fullDescription'].to_s)
    body.css('head').each(&:remove)

    info = [ salary(item['salary'] || {}), item.dig('salary', 'comment'), item.dig('city', 'ua'), item.dig('address', 'name') ]
           .filter_map { |part| part.to_s.squish.presence }.join(' · ')
    [ info.presence && "<p>#{ERB::Util.html_escape(info)}</p>", content_html(body).presence ].compact.join
  end

  # "27 000–33 700 грн" (a range), "20 000 грн" (one figure), or nil when none is given.
  def salary(salary)
    amounts = [ salary['amountFrom'], salary['amountTo'] ].map(&:to_i).select(&:positive?).uniq
    amounts = [ salary['amount'].to_i ].select(&:positive?) if amounts.empty?
    return if amounts.empty?

    "#{amounts.map { |amount| ActiveSupport::NumberHelper.number_to_delimited(amount, delimiter: ' ') }.join('–')} грн"
  end
end
