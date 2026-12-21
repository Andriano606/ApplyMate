# frozen_string_literal: true

# Wellfound (ex-AngelList Talent). Its pages are Next.js server renders: the data sits in
# `<script id="__NEXT_DATA__">` as an Apollo cache (`props.pageProps.apolloState.data`,
# entities keyed `Typename:id`, references as `{"__ref": …}`). Every live vacancy is reached
# in three levels, all discovered while scraping (discovers_pages?):
#
# 1. #list_pages — the hiring-company directory (`/browse/startups-hiring`) links one page per
#    first letter; each letter page 1 is a DirectoryPage.
# 2. A DirectoryPage lists ~200 hiring companies (`seoBrowseStartupsHiring(…)`) and says how
#    many pages its letter has (`totalPages`) → CompanyPage 1 of each company + the letter's
#    other DirectoryPages.
# 3. A CompanyPage (`/company/<slug>/jobs?page=N`) lists 20 of the company's jobs and says how
#    many pages it has (`totalPageCount`) → its other CompanyPages.
#
# The description comes from each job's page (JSON-LD JobPosting) in the detail pass.
#
# The GraphQL API is behind Turnstile, `/_next/data` answers 404, sitemaps have no jobs, the
# role/location landing pages show ≤ 3 jobs per company, and `/startups?page=N` stops at a
# ~10k-result window — so the directory is the only full path.
class ApplyMate::Scraper::Wellfound < ApplyMate::Scraper::Base
  BASE_URL      = 'https://wellfound.com'
  DIRECTORY_URL = "#{BASE_URL}/browse/startups-hiring".freeze
  LETTER_PATH   = '/browse/startups-hiring/name/'
  JOBS_URL      = "#{BASE_URL}/jobs".freeze

  # ~100 directory pages + ~14k companies + their extra job pages (~16k keys per run, Dec 2026)
  # with ~2× headroom. Hitting it keeps the source's stale vacancies for that run.
  MAX_PAGES = 30_000

  NEXT_DATA = %r{<script[^>]*\bid="__NEXT_DATA__"[^>]*>(.*?)</script>}m
  LD_JSON   = %r{<script[^>]*\btype="application/ld\+json"[^>]*>(.*?)</script>}m

  # Wellfound's own rate-limit / bot page ("Security Check | Wellfound"): 429 or 403, or any
  # status — a blocked proxy, never data.
  SECURITY_CHECK  = %r{<title>\s*Security Check\s*\|\s*Wellfound}i
  # Every page of Wellfound's own ("<what> | Wellfound").
  WELLFOUND_TITLE = %r{<title>[^<]*\|\s*Wellfound\s*</title>}i

  # One page of a letter of the company directory.
  DirectoryPage = Data.define(:letter, :number)
  # One page of a company's job list.
  CompanyPage = Data.define(:slug, :number)

  def self.listing_url(_source)
    JOBS_URL
  end

  def self.proxy_site
    'wellfound'
  end

  def self.discovers_pages?
    true
  end

  def self.max_pages
    MAX_PAGES
  end

  # A directory page leads to ~200 companies (page 1 to a whole letter).
  def self.critical_page?(key)
    key.is_a?(DirectoryPage)
  end

  # The listing has only a truncated snippet; the full description is on the job's page.
  def self.fetches_description?
    true
  end

  def initialize(source, client)
    @source = source
    @client = client
  end

  # Page 1 of every letter the directory links. None means a block page.
  def list_pages
    letters = Nokogiri::HTML(fetch_page(DIRECTORY_URL).body.to_s).css(%(a[href^="#{LETTER_PATH}"])).filter_map do |link|
      link['href'][%r{\A#{LETTER_PATH}([a-z0-9]+)\z}o, 1]
    end
    raise DeadProxyError, 'no directory letters (proxy blocked)' if letters.empty?

    letters.uniq.map { |letter| DirectoryPage.new(letter:, number: 1) }
  end

  # `page` is a DirectoryPage or a CompanyPage. Returns a Listing; a page that should carry data
  # but does not (block page, no page data, no directory/job list) raises DeadProxyError —
  # never an empty Listing, which would drop that part of the site from the run.
  def fetch_listing(page:)
    case page
    when DirectoryPage then directory_listing(page)
    when CompanyPage   then company_listing(page)
    else raise ArgumentError, "not a Wellfound page: #{page.inspect}"
    end
  end

  # The job's page has no __NEXT_DATA__. Most carry a JSON-LD JobPosting whose `description` is
  # the employer's HTML; jobs Wellfound imports from big employers' career sites (~75% of the
  # bank, Dec 2026) have none and show the same HTML only in the page's #job-description.
  # Led by one line of what the page shows as badges (location / remote, employment type,
  # salary) so it stays searchable. nil — the job is gone (404) or Wellfound's page has no
  # description: the sync retries it at most MAX_VACANCY_RETRIES times. Anything else without
  # one is not Wellfound's page — a blocked proxy.
  def fetch_description(url)
    response = fetch_page(url)
    body     = response.body.to_s
    posting  = job_posting(body)
    return description_html(posting_info(posting), Nokogiri::HTML::DocumentFragment.parse(posting['description'].to_s)) if posting

    page = Nokogiri::HTML(body)
    node = page.at_css('#job-description')
    return description_html(badges_info(page), node) if node
    return nil if response.status == 404 || body.match?(WELLFOUND_TITLE)

    raise DeadProxyError, "HTTP #{response.status} not a Wellfound page (proxy blocked)"
  end

  private

  def directory_listing(page)
    data = page_data(page_url("#{BASE_URL}#{LETTER_PATH}#{page.letter}", page.number))
    return empty_listing if data.nil?

    talent        = apollo(data).dig('ROOT_QUERY', 'talent') || {}
    _, directory  = talent.find { |key, _| key.start_with?('seoBrowseStartupsHiring(') }
    total         = directory.is_a?(Hash) ? directory['totalPages'] : nil
    raise DeadProxyError, 'no company directory (page data changed or blocked)' unless total.is_a?(Integer)
    # Past the letter's last page (it shrank during the run) Wellfound fills the page with
    # unrelated companies — not this letter's.
    return empty_listing if page.number > total

    slugs = Array(directory['startups']).filter_map { |ref| entity(data, ref)&.dig('slug').presence }
    raise DeadProxyError, 'empty company directory page' if slugs.empty?

    Listing.new(
      vacancies: [],
      pages:     slugs.map { |slug| CompanyPage.new(slug:, number: 1) } +
                 (2..total).map { |number| DirectoryPage.new(letter: page.letter, number:) }
    )
  end

  def company_listing(page)
    data = page_data(page_url("#{BASE_URL}/company/#{page.slug}/jobs", page.number))
    return empty_listing if data.nil?

    root     = apollo(data)['ROOT_QUERY'] || {}
    _, ref   = root.find { |key, _| key.start_with?('startup(') }
    startup  = entity(data, ref)
    raise DeadProxyError, 'no company data (page data changed or blocked)' unless startup

    jobs  = job_connection(startup)
    total = jobs&.dig('totalPageCount')
    raise DeadProxyError, 'no job list (page data changed or blocked)' unless total.is_a?(Integer)
    # A page past the company's last one redirects to the last page: its jobs are already
    # (or will be) taken from that page's own key.
    return empty_listing if rendered_page(data) != page.number

    vacancies = Array(jobs['edges']).filter_map do |edge|
      job = entity(data, edge.is_a?(Hash) && edge['node'])
      vacancy(job, startup) if job
    end
    Listing.new(vacancies:, pages: (2..total).map { |number| CompanyPage.new(slug: page.slug, number:) })
  end

  # The paginated job list (`jobListingsConnection({"after":…,"first":20,…})`). The page also
  # carries a 10-job preview connection whose listings — and other companies' related jobs —
  # are in the same cache, so jobs are taken only from this connection's edges.
  def job_connection(startup)
    startup.each do |key, value|
      next unless key.start_with?('jobListingsConnection(')

      args = JSON.parse(key[/\((.*)\)\z/m, 1].to_s)
      return value if args.is_a?(Hash) && args.key?('after') && value.is_a?(Hash)
    rescue JSON::ParserError
      next
    end
    nil
  end

  def vacancy(job, startup)
    id = job['id'].to_s
    # No description here on purpose: it comes from the job's page in the detail pass
    # (fetches_description? == true); the snippet in the listing is truncated.
    ApplyMate::Operation::Struct.new(
      source_id:        @source.id,
      title:            job['title'].to_s.squish,
      url:              "#{JOBS_URL}/#{id}-#{job['slug']}",
      company_name:     startup['name'].to_s.squish.presence,
      company_icon_url: startup['logoUrl'].presence,
      external_id:      id
    )
  end

  # The page's parsed __NEXT_DATA__, or nil for Wellfound's own "404: Page not found" (the
  # company or letter is gone). A page without it is not Wellfound's — a blocked proxy.
  def page_data(url)
    response = fetch_page(url)
    json     = response.body.to_s[NEXT_DATA, 1]
    raise DeadProxyError, "HTTP #{response.status} without page data (proxy blocked)" if json.nil?

    data = JSON.parse(json)
    return nil if data.dig('props', 'pageProps', 'error', 'statusCode') == 404

    data
  rescue JSON::ParserError
    raise DeadProxyError, 'unreadable page data (truncated response)'
  end

  # A response that is not Wellfound's Security Check page.
  def fetch_page(url)
    response = via_proxy { @client.get(url) }
    body     = response.body.to_s
    raise DeadProxyError, "HTTP #{response.status} Security Check" if body.match?(SECURITY_CHECK)

    response
  end

  def apollo(data)
    cache = data.dig('props', 'pageProps', 'apolloState', 'data')
    raise DeadProxyError, 'no Apollo cache in page data' unless cache.is_a?(Hash)

    cache
  end

  def entity(data, ref)
    key = ref.is_a?(Hash) ? ref['__ref'] : nil
    key && apollo(data)[key]
  end

  # The page number Wellfound rendered (Next.js query) — differs from the requested one after a
  # redirect.
  def rendered_page(data)
    Integer(data.dig('query', 'page') || 1, exception: false)
  end

  def page_url(path, number)
    number == 1 ? path : "#{path}?page=#{number}"
  end

  def empty_listing
    Listing.new(vacancies: [], pages: [])
  end

  def job_posting(body)
    body.scan(LD_JSON).each do |(json)|
      posting = JSON.parse(json)
      return posting if posting.is_a?(Hash) && posting['@type'] == 'JobPosting'
    rescue JSON::ParserError
      next
    end
    nil
  end

  def description_html(info, node)
    [ info.presence && "<p>#{ERB::Util.html_escape(info)}</p>", content_html(node) ].compact.join.presence
  end

  # "$143k – $194k · Seattle · 3 years of exp · Full Time" — the badges under the job's title
  # on a page without a JobPosting ("|" separators dropped).
  def badges_info(page)
    page.css('h1 + ul > li').map { |li| li.text.delete('|').squish }.compact_blank.join(' · ')
  end

  # "Remote (United States) · Full time · USD 229,000–324,000 / year" — from the posting's own
  # fields, whichever are present.
  def posting_info(posting)
    [ posting_location(posting), Array.wrap(posting['employmentType']).map { |type| type.to_s.humanize }.join(', '),
      posting_salary(posting['baseSalary']) ].compact_blank.join(' · ')
  end

  def posting_location(posting)
    places = Array.wrap(posting['jobLocation']).filter_map { |place| place.is_a?(Hash) ? place.dig('address', 'addressLocality') : nil }
    if posting['jobLocationType'] == 'TELECOMMUTE'
      regions = Array.wrap(posting['applicantLocationRequirements']).filter_map { |region| region.is_a?(Hash) ? region['name'] : nil }
      places.unshift(regions.any? ? "Remote (#{regions.join(', ')})" : 'Remote')
    end
    places.uniq.join(', ')
  end

  def posting_salary(salary)
    value = salary.is_a?(Hash) ? salary['value'] : nil
    return unless value.is_a?(Hash)

    amounts = [ value['minValue'], value['maxValue'] ].compact.uniq.map { |amount| ActiveSupport::NumberHelper.number_to_delimited(amount.to_i, delimiter: ',') }
    return if amounts.empty?

    unit = value['unitText'].to_s.downcase.presence
    [ salary['currency'], amounts.join('–') ].compact.join(' ') + (unit ? " / #{unit}" : '')
  end
end
