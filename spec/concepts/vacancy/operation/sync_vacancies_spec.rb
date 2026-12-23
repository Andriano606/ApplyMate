# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Operation::SyncVacancies, type: :operation do
  include_context 'with ProxyMate'

  # One working proxy per site unless an example says otherwise; every refill gets [].
  let(:djinni_proxies) { [ proxy_mate_row(1) ] }
  let(:dou_proxies)    { [ proxy_mate_row(1) ] }

  before do
    stub_proxy_mate('djinni', djinni_proxies)
    stub_proxy_mate('dou', dou_proxies)
    # Reduce async concurrency so tests finish instantly instead of spinning
    # through thousands of fiber iterations with mocked HTTP responses.
    stub_const('Vacancy::Operation::SyncVacancies::WORKERS_PER_SOURCE', 1)
    stub_const('Vacancy::Operation::SyncVacancies::DESCRIPTION_WORKERS', 1)
    stub_const('ApplyMate::Scraper::Base::MAX_PAGES', 3)
    stub_const('Vacancy::Operation::SyncVacancies::LAST_PAGE_CONFIRMATIONS', 1)
    # Refill only once the pool is empty, without waiting: a run with one proxy finishes in
    # milliseconds, and the dead-proxy examples must not idle through REFILL_INTERVAL.
    stub_const('Vacancy::Operation::SyncVacancies::ProxyPool::MIN_READY', 1)
    stub_const('Vacancy::Operation::SyncVacancies::ProxyPool::REFILL_INTERVAL', 0)
    # Lift the per-proxy use limit so the handful of test proxies serve every request at once;
    # MAX_USES / USE_INTERVAL themselves are covered in sync_vacancies_proxy_pool_spec.rb.
    stub_const('Vacancy::Operation::SyncVacancies::ProxyPool::USE_INTERVAL', 0)
    stub_const('Vacancy::Operation::SyncVacancies::ProxyPool::MAX_USES', 1_000)
    # Stub Elasticsearch import on Vacancy relation
    without_partial_double_verification do
      allow_any_instance_of(ActiveRecord::Relation).to receive(:import)
    end
    allow(Vacancy.__elasticsearch__).to receive(:refresh_index!)
    # Stub sleep to avoid real delays in tests
    allow_any_instance_of(ApplyMate::Scraper::Djinni).to receive(:sleep)
    allow_any_instance_of(ApplyMate::Scraper::Dou).to receive(:sleep)
  end

  describe 'Djinni source' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let(:djinni_html_content) { file_fixture('djinni/list/vacancies_page.html').read }
    let(:operation) { described_class.new(sources: [ source_djinni ]) }

    before do
      # Stub the HTTP client to return the Djinni fixture. Out-of-range pages redirect
      # to /jobs/ — that (final_url == JOB_LIST_URL), not an empty body, is the real
      # last-page signal the scraper relies on.
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('djinni.co')) do |_instance, url|
        if url.include?('page=1') || !url.include?('page=')
          ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
        else
          ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 200, ApplyMate::Scraper::Djinni::JOB_LIST_URL)
        end
      end
    end

    it 'syncs 15 vacancies' do
      expect {
        operation.call
      }.to change { source_djinni.vacancies.count }.by(15)
    end

    context 'with a cache' do
      include_context 'with memory cache'

      let(:totals) { -> { Vacancy::Operation::CountBySource.call.model } }

      it 'expires what was computed from the bank once the source is synced' do
        expect(totals.call).to eq({})

        operation.call

        expect(totals.call).to eq(source_djinni.id => 15)
      end

      it 'expires it when the source failed after saving a part of its vacancies' do
        allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('djinni.co')) do |_instance, url|
          raise ApplyMate::Client::ImpersonateHttp::BinaryError, 'gone' unless url.include?('page=1')

          ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
        end
        expect(totals.call).to eq({})

        operation.call

        expect(totals.call).to eq(source_djinni.id => 15)
      end
    end

    # The host losing curl mid-run is not a proxy failure: the run stops, but the pages already
    # scraped are still saved and no proxy is counted dead.
    it 'keeps already-scraped vacancies when curl-impersonate stops working mid-run' do
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('djinni.co')) do |_instance, url|
        raise ApplyMate::Client::ImpersonateHttp::BinaryError, 'gone' unless url.include?('page=1')

        ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
      end

      events = capture_logged_events

      expect { operation.call }.to change { source_djinni.vacancies.count }.by(15)
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }).to include('dead_proxies' => 0)
    end

    it 'updates existing vacancies' do
      existing_vacancy = create(:vacancy, source: source_djinni, external_id: '860253', title: 'Old Title')
      operation.call
      expect(existing_vacancy.reload.title).to eq('Java Developer')
    end

    it 'removes stale vacancies' do
      stale_vacancy = create(:vacancy, source: source_djinni, external_id: 'stale_id')
      operation.call
      expect(Vacancy.find_by(id: stale_vacancy.id)).to be_nil
    end

    it 'correctly parses all fields' do
      operation.call
      vacancy = source_djinni.vacancies.find_by(external_id: '799019')

      expect(vacancy).to be_present
      expect(vacancy.title).to eq('UI / Visual Designer — eCommerce (Flowers and Gifts, US/Canada)')
      expect(vacancy.company_name).to eq('Lime Vizio')
      expect(vacancy.url).to eq('https://djinni.co/jobs/799019-ui-visual-designer-ecommerce-flowers-and-gift/')
      expect(vacancy.company_icon_url).to eq('https://p.djinni.co/55/69eb49944219b5db50dbec7b84c3d6/lime_vizio_inc_logo_400.jpeg')
      expect(vacancy.description).to include('Lime Vizio runs 6 eCommerce brands')
      # Djinni's description comes from the listing, so the markup is stored there too.
      expect(vacancy.description_html).to include('<p>')
      expect(vacancy.description_html).to include('Lime Vizio runs 6 eCommerce brands')
    end

    it 'asks ProxyMate for djinni proxies in one session of the run, with tokens curl-impersonate can replay' do
      events = capture_logged_events

      operation.call

      session = events.find { |e| e['event'] == 'vacancy_sync_started' }['session_id']
      expect(a_request(:post, proxy_mate_batch_url('djinni')).with(
        headers: { 'Authorization' => "Bearer #{ProxyMateSupport::API_KEY}" },
        body: {
          limit: 1000, order: 'stable', protocols: ApplyMate::Client::ImpersonateHttp.supported_proxy_protocols,
          cloudflare: 'any', session_id: "applymate-#{session}-#{source_djinni.id}", fields: 'minimal',
          succeeded_within: ApplyMate::Client::ProxyMate::SUCCEEDED_WITHIN,
          impersonate_targets: ProxyMateSupport::CURL_TARGETS
        }.to_json
      )).to have_been_made.once
      expect("applymate-#{session}-#{source_djinni.id}").to match(/\A[\w.:-]{1,100}\z/) # ProxyApi::Session::ID_FORMAT
    end

    it 'does not visit vacancy pages — the listing already carries the description' do
      expect_any_instance_of(ApplyMate::Scraper::Djinni).not_to receive(:fetch_description)

      operation.call
    end

    # These events feed the Grafana dashboard (.ai/docs/observability.md); the field
    # names are its contract.
    it 'reports the run to Grafana: pool, listing summary with new/stale counts, result' do
      create(:vacancy, source: source_djinni, external_id: '860253')
      create(:vacancy, source: source_djinni, external_id: 'stale_id')
      events = capture_logged_events

      operation.call

      by_name = events.index_by { |e| e['event'] }
      session = by_name.fetch('vacancy_sync_started')['session_id']
      expect(by_name.fetch('vacancy_sync_started')).to include('sources' => 'Djinni', 'started_at_ms' => session)
      expect(by_name.fetch('vacancy_sync_proxy_pool_ready'))
        .to include('session_id' => session, 'source' => 'Djinni', 'alive' => 1, 'with_clearance' => 0, 'level' => 'info')
      expect(by_name.fetch('vacancy_sync_listing_finished')).to include(
        'session_id' => session, 'source' => 'Djinni', 'result' => 'ok', 'level' => 'info',
        'pages' => 1, 'vacancies' => 15, 'new_vacancies' => 14, 'stale_deleted' => 1, 'vacancies_total' => 15,
        'dead_proxies' => 0, 'failed_requests' => 0, 'errors' => nil, 'retired_proxies' => 0, 'proxy_rounds' => 1
      )
      expect(by_name.fetch('vacancy_sync_listing_finished')['requests']).to be >= 2 # page 1 + the empty last page
      expect(by_name).not_to have_key('vacancy_sync_descriptions_finished')
      expect(by_name.fetch('vacancy_sync_finished')).to include(
        'session_id' => session, 'result' => 'ok', 'sources_ok' => 1, 'sources_failed' => 0,
        'operation' => described_class.name
      )
    end

    context 'when a page within the scraped range returns empty on first request (anti-scraping)' do
      # Two proxies so both fibers can run concurrently without hitting the NO PROXY sleep path.
      let(:djinni_proxies) { [ proxy_mate_row(1), proxy_mate_row(2) ] }

      before do
        stub_const('Vacancy::Operation::SyncVacancies::WORKERS_PER_SOURCE', 2)

        @page1_calls = 0

        # First request to page 1 returns a blocked page (200, no job nodes, NO redirect) —
        # the scraper treats that as a dead proxy and raises, so the page is retried on
        # another proxy and page 1 is fetched twice. Page 3+ redirects to /jobs/ (the real
        # last page). sleep(0.05) yields so fiber 2 can scrape page 2 meanwhile.
        allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
          .with(a_string_including('djinni.co')) do |_instance, url|
            if url.include?('page=1') || !url.include?('page=')
              sleep(0.05)
              @page1_calls += 1
              body = @page1_calls == 1 ? '<html><body></body></html>' : djinni_html_content
              ApplyMate::Client::ImpersonateHttp::Response.new(body, {}, 200, url)
            elsif url.include?('page=2')
              ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
            else
              ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 200, ApplyMate::Scraper::Djinni::JOB_LIST_URL)
            end
          end
      end

      it 'retries the blocked page instead of treating it as the last page, dropping the proxy' do
        events = capture_logged_events

        operation.call

        expect(@page1_calls).to eq(2)
        expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }).to include('dead_proxies' => 1)
      end
    end
  end

  # Pages read from the site (lists_pages?): the category list first — retried on another
  # proxy like any page — then each category feed once; an empty feed is just empty, it
  # neither ends the listing nor gets retried.
  describe 'We Work Remotely source' do
    let!(:source_wwr) do
      create(:source, name: 'We Work Remotely', base_url: 'https://weworkremotely.com/', scraper: 'ApplyMate::Scraper::WeWorkRemotely')
    end
    let(:operation)    { described_class.new(sources: [ source_wwr ]) }
    let(:scraper)      { ApplyMate::Scraper::WeWorkRemotely }
    let(:categories)   { %w[remote-design-jobs remote-product-jobs all-other-remote-jobs] }
    let(:feeds)        { categories.map { |c| format(scraper::FEED_URL, c) } }
    let(:empty_feed)   { '<?xml version="1.0"?><rss version="2.0"><channel><title>WWR</title></channel></rss>' }
    let(:navigation)   { "<html><body><nav>#{categories.map { |c| %(<a href="/categories/#{c}">#{c}</a><a href="/categories/#{c}.rss">rss</a>) }.join}</nav></body></html>" }

    before do
      stub_const('Vacancy::Operation::SyncVacancies::LAST_PAGE_CONFIRMATIONS', 50)
      stub_proxy_mate('we-work-remotely', [ proxy_mate_row(1), proxy_mate_row(2) ])
      @requested = []
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get) do |_instance, url|
        @requested << url
        body =
          case url
          when scraper::CATEGORY_URL
            # The first proxy gets a captcha instead of the category page.
            @requested.count(url) == 1 ? '<html><body>Please verify you are human</body></html>' : navigation
          when feeds[1] then file_fixture('we_work_remotely/feed.rss').read
          else empty_feed
          end
        ApplyMate::Client::ImpersonateHttp::Response.new(body, {}, 200, url)
      end
    end

    it 'reads the categories, retrying a blocked proxy, then every feed once past empty ones' do
      events = capture_logged_events

      expect { operation.call }.to change { source_wwr.vacancies.count }.by(3)
      expect(@requested).to match_array([ scraper::CATEGORY_URL, scraper::CATEGORY_URL, *feeds ])
      expect(source_wwr.vacancies.pluck(:description_html)).to all(be_present)
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }).to include('result' => 'ok', 'pages' => 3, 'dead_proxies' => 1)
    end

    # Termination path of the category-list step: a world that stays broken exhausts the pool.
    it 'stops with NoProxiesError and keeps the stored vacancies when no proxy can read the categories' do
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .and_return(ApplyMate::Client::ImpersonateHttp::Response.new('<html>captcha</html>', {}, 200, scraper::CATEGORY_URL))
      create(:vacancy, source: source_wwr)
      events = capture_logged_events

      expect { operation.call }.not_to(change { source_wwr.vacancies.count })
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' })
        .to include('result' => 'failed', 'error_class' => described_class::NoProxiesError.name, 'pages' => 0)
    end
  end

  # Robota.ua lists one key per branch search page (GraphQL facets); each search page carries the
  # full descriptions, so there is no detail pass.
  describe 'Robota.ua source' do
    let!(:source_robota) { create(:source, name: 'Robota.ua', base_url: 'https://robota.ua/', scraper: 'ApplyMate::Scraper::RobotaUa') }
    let(:operation)      { described_class.new(sources: [ source_robota ]) }
    let(:items)          { JSON.parse(file_fixture('robota_ua/vacancies.json').read).dig('data', 'publishedVacancies', 'items') }
    let(:facets) do
      { data: { publishedVacanciesFacets: { branchesFacets: [ { count: 2, branch: { id: '25' } }, { count: 0, branch: { id: '46' } } ] } } }.to_json
    end

    before do
      stub_proxy_mate('robota', [ proxy_mate_row(1) ])
      @searched = []
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:post) do |_instance, url, body:, **|
        variables = JSON.parse(body)['variables']
        answer =
          if variables.key?('pagination')
            @searched << [ variables.dig('filter', 'branchIds'), variables['pagination'] ]
            page = variables.dig('pagination', 'page').zero? ? items : []
            { data: { publishedVacancies: { totalCount: items.size, items: page } } }.to_json
          else
            facets
          end
        ApplyMate::Client::ImpersonateHttp::Response.new(answer, {}, 200, url)
      end
    end

    it "walks the branch's pages once and stores the vacancies with their descriptions, without a detail pass" do
      expect_any_instance_of(ApplyMate::Scraper::RobotaUa).not_to receive(:fetch_description)
      events = capture_logged_events

      expect { operation.call }.to change { source_robota.vacancies.count }.by(2)
      expect(@searched).to eq([ [ [ '25' ], { 'page' => 0, 'count' => 100 } ] ])
      expect(source_robota.vacancies.pluck(:description_html)).to all(be_present)
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }).to include('result' => 'ok', 'pages' => 1, 'vacancies' => 2)
      expect(events.map { |e| e['event'] }).not_to include('vacancy_sync_descriptions_finished')
    end

    # A cut page list would leave branches unread and delete their vacancies as stale.
    it 'fails the source without deleting anything when the site lists more pages than its max_pages' do
      stub_const('ApplyMate::Scraper::RobotaUa::MAX_PAGES', 0)
      create(:vacancy, source: source_robota)
      events = capture_logged_events

      expect { operation.call }.not_to(change { source_robota.vacancies.count })
      expect(@searched).to be_empty
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' })
        .to include('result' => 'failed', 'error_class' => described_class::TooManyPagesError.name)
    end
  end

  # Pages discovered while scraping (discovers_pages?): the directory index gives the letters,
  # each letter page its companies and next pages, each company page its other job pages.
  describe 'Wellfound source' do
    let!(:source_wf) { create(:source, name: 'Wellfound', base_url: 'https://wellfound.com/', scraper: 'ApplyMate::Scraper::Wellfound') }
    let(:operation)  { described_class.new(sources: [ source_wf ]) }
    let(:scraper)    { ApplyMate::Scraper::Wellfound }
    let(:proxies)    { [ proxy_mate_row(1), proxy_mate_row(2), proxy_mate_row(3) ] }

    before { stub_proxy_mate('wellfound', proxies) }

    def listing_event(events)
      events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }
    end

    # The real scraper on the real pages: letter a links 217 companies over 7 pages; one of them
    # serves Checkr's 48-job list (page 2 is a redirect, so 28 jobs), the others have no jobs;
    # every other letter is gone (Wellfound 404).
    it 'walks the directory down to every company job page and fetches the new descriptions' do
      checkr = 'https://wellfound.com/company/a-different-world-preschool-daycare/jobs'
      pages  = {
        scraper::DIRECTORY_URL                                => 'directory_index',
        'https://wellfound.com/browse/startups-hiring/name/a' => 'directory_letter_page',
        checkr                                                => 'company_jobs_page1',
        "#{checkr}?page=2"                                    => 'company_jobs_out_of_range',
        "#{checkr}?page=3"                                    => 'company_jobs_last_page'
      }
      requested = []
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get) do |_client, url|
        requested << url
        fixture = pages[url] || case url
                                when %r{/name/a\?page=} then 'directory_letter_last_page'
                                when %r{/name/}         then 'company_not_found'
                                when %r{/company/}      then 'company_jobs_empty'
                                when %r{/jobs/\d}       then 'job_detail'
                                end
        ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture("wellfound/#{fixture}.html").read, {}, fixture == 'company_not_found' ? 404 : 200, url)
      end
      stale  = create(:vacancy, source: source_wf, external_id: 'closed')
      events = capture_logged_events

      operation.call

      expect(source_wf.vacancies.count).to eq(28)
      expect(source_wf.vacancies.pluck(:company_name).uniq).to eq([ 'Checkr' ])
      expect(source_wf.vacancies.pluck(:description_html)).to all(start_with('<p>San Francisco · Full time'))
      expect(Vacancy.exists?(stale.id)).to be(false)
      expect(requested.tally.values.uniq).to eq([ 1 ]) # every page once
      expect(requested.count { |url| url.include?('/company/') }).to eq(217 + 2)
      expect(listing_event(events)).to include(
        'result' => 'ok', 'level' => 'info', 'vacancies' => 28, 'stale_deleted' => 1, 'pages_discovered' => 26 + 6 + 217 + 2,
        'pages_failed' => 0
      )
      expect(listing_event(events)).not_to have_key('deletion_skipped')
    end

    context 'with the pages stubbed at the scraper' do
      let(:site) { {} } # key => [external ids, discovered keys], or a lambda raising
      let(:fetched) { [] }

      def vacancy_struct(id)
        ApplyMate::Operation::Struct.new(source_id: source_wf.id, title: "Job #{id}", url: "https://wellfound.com/jobs/#{id}-job",
                                         company_name: 'Acme', company_icon_url: nil, external_id: id)
      end

      before do
        allow_any_instance_of(scraper).to receive(:list_pages).and_return([ 'root' ])
        allow_any_instance_of(scraper).to receive(:fetch_description).and_return('<p>Full description</p>')
        allow_any_instance_of(scraper).to receive(:fetch_listing) do |_scraper, page:|
          fetched << page
          entry = site.fetch(page)
          entry = entry.call if entry.respond_to?(:call)
          ids, keys = entry
          ApplyMate::Scraper::Base::Listing.new(vacancies: ids.map { |id| vacancy_struct(id) }, pages: keys)
        end
      end

      context 'when pages link to each other' do
        let(:site) do
          { 'root' => [ %w[1], %w[x y x root] ], 'x' => [ %w[2], %w[y root] ], 'y' => [ %w[3 1], [] ] }
        end

        it 'fetches every discovered key exactly once and keeps all their vacancies' do
          operation.call

          expect(fetched).to contain_exactly('root', 'x', 'y')
          expect(source_wf.vacancies.pluck(:external_id)).to contain_exactly('1', '2', '3')
        end
      end

      # A worker that finds the queue empty while another still holds a page must wait: that page
      # may add keys. With two workers, x and y then run side by side.
      context 'when the queue is empty while a page is still in flight' do
        let(:in_progress) { [ 0, 0 ] } # [now, max]
        let(:slow) do
          lambda do |result|
            lambda do
              in_progress[0] += 1
              in_progress[1] = [ in_progress[1], in_progress[0] ].max
              sleep(0.3) # longer than the idle worker's 0.2 s poll
              in_progress[0] -= 1
              result
            end
          end
        end
        let(:site) { { 'root' => slow.call([ [], %w[x y] ]), 'x' => slow.call([ %w[1], [] ]), 'y' => slow.call([ %w[2], [] ]) } }

        before { stub_const('Vacancy::Operation::SyncVacancies::WORKERS_PER_SOURCE', 2) }

        it 'keeps the idle worker until the page in flight has added its keys, then ends' do
          Timeout.timeout(10) { operation.call }

          expect(fetched).to contain_exactly('root', 'x', 'y')
          expect(in_progress[1]).to eq(2)
          expect(source_wf.vacancies.pluck(:external_id)).to contain_exactly('1', '2')
        end
      end

      context 'when the site links more pages than Scraper.max_pages' do
        let(:site) { { 'root' => [ %w[1], %w[a b c d] ], 'a' => [ %w[2], [] ], 'b' => [ %w[3], [] ] } }

        let(:cache) { ActiveSupport::Cache::MemoryStore.new }

        before do
          stub_const('ApplyMate::Scraper::Wellfound::MAX_PAGES', 3)
          allow(Rails).to receive(:cache).and_return(cache)
          cache.write("vacancy_sync/listed_vacancies/#{source_wf.id}", 10)
        end

        it 'fetches only up to the cap, keeps the stale vacancies of that run and the shortfall baseline' do
          stale  = create(:vacancy, source: source_wf, external_id: 'closed')
          events = capture_logged_events

          operation.call

          expect(fetched).to contain_exactly('root', 'a', 'b')
          expect(Vacancy.exists?(stale.id)).to be(true)
          expect(cache.read("vacancy_sync/listed_vacancies/#{source_wf.id}")).to eq(10) # an incomplete run does not lower it
          expect(listing_event(events)).to include('result' => 'ok', 'pages_discovered' => 3, 'stale_deleted' => 0,
                                                   'deletion_skipped' => 'capped', 'level' => 'warn')
        end
      end

      context 'when one page is broken for every proxy' do
        let(:site) do
          { 'root' => [ %w[1], %w[broken ok] ], 'ok' => [ %w[2], [] ],
            'broken' => -> { raise ApplyMate::Scraper::Base::DeadProxyError, 'no job list (page data changed or blocked)' } }
        end

        before { stub_const('Vacancy::Operation::SyncVacancies::PageDiscovery::MAX_ATTEMPTS', 2) }

        it 'gives the page up after MAX_ATTEMPTS, finishes the rest and keeps the stale vacancies' do
          stale  = create(:vacancy, source: source_wf, external_id: 'closed')
          events = capture_logged_events

          operation.call

          expect(fetched.count('broken')).to eq(2)
          expect(source_wf.vacancies.pluck(:external_id)).to contain_exactly('1', '2', 'closed')
          expect(Vacancy.exists?(stale.id)).to be(true)
          expect(listing_event(events)).to include('result' => 'ok', 'pages_failed' => 1, 'dead_proxies' => 2,
                                                   'deletion_skipped' => 'failed_pages')
        end
      end

      # A new pool round hands out the dead proxies first: that burst must spread over the queue,
      # not use up one page's attempts.
      context 'when a burst of dead proxies hits the first pages' do
        let(:burst) { [ 2 ] }
        let(:page)  do
          lambda do |ids|
            lambda do
              if burst[0].positive?
                burst[0] -= 1
                raise ApplyMate::Scraper::Base::DeadProxyError, 'HTTP 429'
              end
              [ ids, [] ]
            end
          end
        end
        let(:site) { { 'root' => [ [], %w[a b c] ], 'a' => page.call(%w[1]), 'b' => page.call(%w[2]), 'c' => page.call(%w[3]) } }

        before { stub_const('Vacancy::Operation::SyncVacancies::PageDiscovery::MAX_ATTEMPTS', 2) }

        it 'retries a failed page after the others, so no working page is given up' do
          events = capture_logged_events

          operation.call

          expect(fetched).to eq(%w[root a b c a b])
          expect(source_wf.vacancies.pluck(:external_id)).to contain_exactly('1', '2', '3')
          expect(listing_event(events)).to include('pages_failed' => 0, 'dead_proxies' => 2)
          expect(listing_event(events)).not_to have_key('deletion_skipped')
        end
      end

      # A directory page hides ~200 companies: losing one is never "few enough failed pages".
      context 'when a critical page is given up' do
        let(:others) { (1..150).map { |n| "k#{n}" } }
        let(:site) do
          { 'root' => [ %w[1], [ 'dir', *others ] ],
            'dir'  => -> { raise ApplyMate::Scraper::Base::DeadProxyError, 'no company directory (page data changed or blocked)' } }
            .merge(others.index_with { [ [], [] ] })
        end

        before do
          stub_const('Vacancy::Operation::SyncVacancies::PageDiscovery::MAX_ATTEMPTS', 2)
          allow(scraper).to receive(:critical_page?).and_call_original
          allow(scraper).to receive(:critical_page?).with('dir').and_return(true)
        end

        it 'keeps the stale vacancies though under 1% of the pages failed' do
          stale  = create(:vacancy, source: source_wf, external_id: 'closed')
          events = capture_logged_events

          operation.call

          expect(Vacancy.exists?(stale.id)).to be(true)
          expect(listing_event(events)).to include('result' => 'ok', 'pages_discovered' => 152, 'pages_failed' => 1,
                                                   'deletion_skipped' => 'critical_pages')
        end
      end

      # Termination when the world stays broken: every proxy dies on every page.
      context 'when no proxy gets through' do
        let(:proxies) { [ proxy_mate_row(1) ] }
        let(:site)    { { 'root' => -> { raise ApplyMate::Scraper::Base::DeadProxyError, 'HTTP 403 Security Check' } } }

        it 'stops with NoProxiesError and deletes nothing' do
          stale  = create(:vacancy, source: source_wf, external_id: 'closed')
          events = capture_logged_events

          Timeout.timeout(10) { operation.call }

          expect(Vacancy.exists?(stale.id)).to be(true)
          expect(listing_event(events)).to include('result' => 'failed', 'error_class' => described_class::NoProxiesError.name,
                                                   'pages_failed' => 0)
          expect(listing_event(events)).not_to have_key('stale_deleted')
        end
      end

      # An index or directory page that lists only part of the site looks like a complete run.
      context 'when a run collects far fewer vacancies than the previous one' do
        let(:site) { { 'root' => [ %w[1], [] ] } }
        let(:cache) { ActiveSupport::Cache::MemoryStore.new }

        before do
          allow(Rails).to receive(:cache).and_return(cache)
          cache.write("vacancy_sync/listed_vacancies/#{source_wf.id}", 10)
        end

        it 'keeps the stale vacancies once, and deletes them on the next run that confirms the drop' do
          stale  = create(:vacancy, source: source_wf, external_id: 'closed')
          events = capture_logged_events

          described_class.new(sources: [ source_wf ]).call
          expect(Vacancy.exists?(stale.id)).to be(true)
          expect(listing_event(events)).to include('deletion_skipped' => 'shortfall', 'stale_deleted' => 0)

          stub_proxy_mate('wellfound', proxies)
          described_class.new(sources: [ source_wf ]).call
          expect(Vacancy.exists?(stale.id)).to be(false)
        end
      end
    end
  end

  describe 'DOU source' do
    let!(:source_dou) { create(:source, name: 'Dou', base_url: 'https://jobs.dou.ua', scraper: 'ApplyMate::Scraper::Dou') }
    let(:dou_html_content) { file_fixture('dou/list/vacancies_page.html').read }
    let(:operation) { described_class.new(sources: [ source_dou ]) }

    before do
      # Every source is driven through ImpersonateHttp (Scraper.http_client_class);
      # stub that client.
      # Stub the HTTP client to return sequential detail files for DOU vacancies
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('jobs.dou.ua/companies/')) do |_instance, _url|
        @dou_detail_index ||= 0
        @dou_detail_index += 1
        @dou_detail_index = 1 if @dou_detail_index > 20
        ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture("dou/list/details/#{@dou_detail_index}.html").read, {}, 200)
      end

      # Stub DOU XHR listing: page 1 (count=0) returns vacancies; subsequent pages
      # return empty HTML with last:true so the scraper stops pagination naturally.
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:post)
        .with(ApplyMate::Scraper::Dou::XHR_URL, any_args) do |_instance, url, body:, **|
          count = URI.decode_www_form(body.to_s).to_h['count'].to_i
          response_body = count == 0 ? { html: dou_html_content, last: false }.to_json
                                     : { html: '', last: true }.to_json
          ApplyMate::Client::ImpersonateHttp::Response.new(response_body, {}, 200, url)
        end

      # Stub DOU session initialization
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(
        ApplyMate::Scraper::Dou::VACANCIES_URL
      ).and_return(ApplyMate::Client::ImpersonateHttp::Response.new('', { 'set-cookie' => 'csrftoken=test_token;' }, 200))
    end

    it 'syncs 20 vacancies' do
      expect {
        operation.call
      }.to change { source_dou.vacancies.count }.by(20)
    end

    it 'updates existing vacancies' do
      existing_vacancy = create(:vacancy, source: source_dou, external_id: '355313', title: 'Old Title')
      operation.call
      expect(existing_vacancy.reload.title).to eq('Account Executive')
    end

    it 'removes stale vacancies' do
      stale_vacancy = create(:vacancy, source: source_dou, external_id: 'stale_id')
      operation.call
      expect(Vacancy.find_by(id: stale_vacancy.id)).to be_nil
    end

    it 'correctly parses all fields' do
      operation.call
      # Vacancy 357292 (Senior Customer Success Manager at GrowthBand)
      vacancy = source_dou.vacancies.find_by(external_id: '357292')

      expect(vacancy).to be_present
      expect(vacancy.title).to eq('Senior Customer Success Manager')
      expect(vacancy.company_name).to eq('GrowthBand')
      expect(vacancy.url).to eq('https://jobs.dou.ua/companies/growthband/vacancies/357292/')
      expect(vacancy.company_icon_url).to eq('https://s.dou.ua/img/static/favicons/32_pWIJ8Qp.png')

      # Verify that the description was scraped correctly from the detail fixture
      # Taking a significant block from the first 20 lines for comparison
      expect(vacancy.description).to include('віддалено $1800–2500')
      expect(vacancy.description).to include('GrowthBand runs done-for-you lead generation for mid-market B2B companies')
      expect(vacancy.description).to include('You own the client relationship completely')
    end

    it 'keeps the employer markup so the vacancy page can render it' do
      operation.call
      vacancy = source_dou.vacancies.find_by(external_id: '357292')

      expect(vacancy.description_html).to include('<p><strong>TL;DR</strong></p>')
      expect(vacancy.description_html).to include('<li>')
      # The tracking script inside the detail page must never reach the database.
      expect(vacancy.description_html).not_to include('<script')
      # …and the plain-text column stays a projection of that same markup.
      expect(vacancy.description).not_to include('<p>')
      expect(vacancy.description).to include('TL;DR')
    end

    it 'asks ProxyMate for dou proxies including ones that carry a Cloudflare clearance' do
      operation.call

      expect(a_request(:post, proxy_mate_batch_url('dou'))
        .with(body: hash_including('cloudflare' => 'any', 'protocols' => ApplyMate::Client::ImpersonateHttp.supported_proxy_protocols,
                                   'impersonate_targets' => ProxyMateSupport::CURL_TARGETS)))
        .to have_been_made.at_least_once
    end

    context 'when ProxyMate runs another curl-impersonate release' do
      before { stub_proxy_mate_json(:get, '/api/v1/meta', proxy_mate_meta_body(release: 'v9.9.9')) }

      it 'asks only for tokens bound to our default target and says why' do
        events = capture_logged_events

        operation.call

        expect(a_request(:post, proxy_mate_batch_url('dou')).with(body: hash_including('impersonate_targets' => [ 'chrome146' ])))
          .to have_been_made.at_least_once
        expect(events.find { |e| e['event'] == 'vacancy_sync_curl_impersonate_mismatch' }).to include(
          'release' => ApplyMate::Client::ImpersonateHttp::RELEASE, 'proxy_mate_release' => 'v9.9.9', 'level' => 'warn'
        )
      end
    end

    context 'when ProxyMate meta is unavailable' do
      before { stub_request(:get, "#{ProxyMateSupport::URL}/api/v1/meta").to_timeout }

      it 'still syncs, asking only for our default target' do
        events = capture_logged_events

        expect { operation.call }.to change { source_dou.vacancies.count }.by(20)
        expect(a_request(:post, proxy_mate_batch_url('dou')).with(body: hash_including('impersonate_targets' => [ 'chrome146' ])))
          .to have_been_made.at_least_once
        expect(events.find { |e| e['event'] == 'vacancy_sync_proxy_mate_lookup_failed' }).to include('lookup' => 'meta', 'level' => 'warn')
      end
    end

    context 'when the proxy comes with a Cloudflare clearance' do
      let(:dou_proxies) do
        [ proxy_mate_row(7, url: 'socks5h://203.0.113.7:1080',
                            cloudflare: { cookie: 'cf_clearance=tok', user_agent: 'Mozilla/5.0 Firefox/147.0', impersonate: 'firefox147' }) ]
      end

      it 'drives every request through that proxy with the clearance' do
        allow(ApplyMate::Client::ImpersonateHttp).to receive(:new).and_call_original

        operation.call

        clearance = ApplyMate::Client::ProxyMate::Clearance.new(cookie: 'cf_clearance=tok', user_agent: 'Mozilla/5.0 Firefox/147.0',
                                                                impersonate: 'firefox147')
        expect(ApplyMate::Client::ImpersonateHttp).to have_received(:new)
          .with(hash_including(proxy: 'socks5h://203.0.113.7:1080', clearance: clearance)).at_least(:once)
        expect(ApplyMate::Client::ImpersonateHttp).not_to have_received(:new).with(hash_including(clearance: nil))
        expect(source_dou.vacancies.count).to eq(20)
      end
    end

    it 'reports the description pass to Grafana' do
      events = capture_logged_events

      operation.call

      expect(events.find { |e| e['event'] == 'vacancy_sync_descriptions_finished' }).to include(
        'source' => 'Dou', 'result' => 'ok', 'missing' => 20, 'fetched' => 20, 'gave_up' => 0,
        'requests' => 20, 'empty_responses' => 0
      )
    end

    it 'visits each vacancy page to fetch descriptions' do
      fetch_count = 0
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .with(a_string_including('jobs.dou.ua/companies/')) do |_instance, _url|
          fetch_count += 1
          @dou_detail_index ||= 0
          @dou_detail_index += 1
          @dou_detail_index = 1 if @dou_detail_index > 20
          ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture("dou/list/details/#{@dou_detail_index}.html").read, {}, 200)
        end

      operation.call
      expect(fetch_count).to eq(20)
      expect(source_dou.vacancies.pluck(:description).compact.size).to eq(20)
    end

    # The description pass takes hours; the vacancies the listing found are shown before it ends.
    it 'expires the bank cache after the listing and after every batch of descriptions' do
      stub_const('Vacancy::Operation::SyncVacancies::VACANCY_FETCH_BATCH', 10)
      described = -> { source_dou.vacancies.where.not(description_html: [ nil, '' ]).count }
      seen      = []
      allow(Vacancy::BankCache).to receive(:expire!) { seen << [ source_dou.vacancies.count, described.call ] }

      operation.call

      expect(seen.uniq).to eq([ [ 20, 0 ], [ 20, 10 ], [ 20, 20 ] ])
    end

    it 'fetches descriptions even when vacancies are streamed in several batches' do
      stub_const('Vacancy::Operation::SyncVacancies::VACANCY_FETCH_BATCH', 5)
      operation.call
      expect(source_dou.vacancies.pluck(:description).compact.size).to eq(20)
    end

    # A batch of a slow source takes hours: what is fetched must reach the DB before the batch
    # ends, so a stopped run loses at most one unwritten buffer.
    it 'writes descriptions every DESCRIPTION_FLUSH_SIZE, before the batch ends' do
      stub_const('Vacancy::Operation::SyncVacancies::DESCRIPTION_FLUSH_SIZE', 5)
      written_at_last_fetch = nil
      fetches = 0
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .with(a_string_including('jobs.dou.ua/companies/')) do |_instance, _url|
          fetches += 1
          written_at_last_fetch = source_dou.vacancies.where.not(description_html: [ nil, '' ]).count if fetches == 20
          ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture("dou/list/details/#{fetches}.html").read, {}, 200)
        end

      operation.call

      expect(written_at_last_fetch).to be >= 15
      expect(source_dou.vacancies.where.not(description_html: [ nil, '' ]).count).to eq(20)
    end

    # A worker that kept its connection after a flush would hold it until the batch ends: a few
    # such workers drain the pool, and the phase dies with ConnectionTimeoutError.
    it 'holds no DB connection while a worker fetches a page, even after it has written descriptions' do
      stub_const('Vacancy::Operation::SyncVacancies::DESCRIPTION_FLUSH_SIZE', 5)
      held = []
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .with(a_string_including('jobs.dou.ua/companies/')) do |_instance, _url|
          held << ActiveRecord::Base.connection_pool.active_connection?.present?
          ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture("dou/list/details/#{held.size}.html").read, {}, 200)
        end

      operation.call

      expect(held).to eq([ false ] * 20)
    end

    context 'with descriptions_only: true (resuming a run stopped in Phase 2)' do
      let(:operation) { described_class.new(sources: [ source_dou, source_djinni ], descriptions_only: true) }
      let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }

      it 'skips the listing and fetches only the descriptions still missing' do
        done    = create(:vacancy, source: source_dou, external_id: 'done', description_html: '<p>Kept</p>', description: 'Kept')
        pending = create(:vacancy, source: source_dou, external_id: 'pending', url: 'https://jobs.dou.ua/companies/acme/vacancies/1/',
                                   description_html: nil, description: nil)
        expect_any_instance_of(ApplyMate::Client::ImpersonateHttp).not_to receive(:post)
        expect_any_instance_of(ApplyMate::Scraper::Djinni).not_to receive(:fetch_listing)
        events = capture_logged_events

        operation.call

        expect(pending.reload.description_html).to be_present
        expect(done.reload.description_html).to eq('<p>Kept</p>')
        expect(source_dou.vacancies.count).to eq(2) # no listing → nothing deleted as stale
        expect(events.map { |e| e['event'] }).not_to include('vacancy_sync_listing_finished')
        expect(events.find { |e| e['event'] == 'vacancy_sync_started' })
          .to include('sources' => 'Dou', 'descriptions_only' => true)
        expect(events.find { |e| e['event'] == 'vacancy_sync_descriptions_finished' })
          .to include('result' => 'ok', 'missing' => 1, 'fetched' => 1)
        expect(events.find { |e| e['event'] == 'vacancy_sync_finished' }).to include('result' => 'ok')
      end
    end
  end

  describe 'Global behavior' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let(:djinni_html_content) { file_fixture('djinni/list/vacancies_page.html').read }

    before do
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).and_return(ApplyMate::Client::ImpersonateHttp::Response.new('<html></html>', {}, 200, ''))
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('djinni.co')) do |_instance, url|
        if url.include?('page=1') || !url.include?('page=')
          ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
        else
          ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 200, ApplyMate::Scraper::Djinni::JOB_LIST_URL)
        end
      end
    end

    it 'triggers Elasticsearch indexing for each batch' do
      without_partial_double_verification do
        expect_any_instance_of(ActiveRecord::Relation).to receive(:import).at_least(:once)
      end
      described_class.call
    end
  end

  describe 'RAM buffer flushing' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let(:djinni_html_content) { file_fixture('djinni/list/vacancies_page.html').read }
    let(:operation) { described_class.new(sources: [ source_djinni ]) }

    before do
      # Every page returns the same 15-vacancy listing, so each scraped page adds to
      # the buffer and (with a tiny limit) triggers a mid-run flush instead of waiting
      # for the final flush.
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .with(a_string_including('djinni.co')) do |_instance, url|
          ApplyMate::Client::ImpersonateHttp::Response.new(djinni_html_content, {}, 200, url)
        end
    end

    it 'flushes mid-run on the buffer limit and persists every vacancy exactly once' do
      stub_const('Vacancy::Operation::SyncVacancies::VACANCY_BUFFER_LIMIT', 5)

      flush_count = 0
      allow(Vacancy).to receive(:upsert_all).and_wrap_original do |orig, *args, **kwargs|
        flush_count += 1
        orig.call(*args, **kwargs)
      end

      operation.call

      # MAX_PAGES is stubbed to 3 and every page has data, so the limit is crossed on
      # each page → several mid-run flushes (not a single final flush).
      expect(flush_count).to be > 1
      # Same external_ids upserted repeatedly — idempotent, and no appends lost across
      # the buffer swap.
      expect(source_djinni.vacancies.count).to eq(15)
    end
  end

  describe 'when a source has no live proxy at the start' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let!(:source_dou)    { create(:source, name: 'Dou', base_url: 'https://jobs.dou.ua', scraper: 'ApplyMate::Scraper::Dou') }

    before do
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get).with(a_string_including('djinni.co')) do |_instance, url|
        if url.include?('page=1') || !url.include?('page=')
          ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture('djinni/list/vacancies_page.html').read, {}, 200, url)
        else
          ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 200, ApplyMate::Scraper::Djinni::JOB_LIST_URL)
        end
      end
    end

    it 'skips that source, syncs the others and reports the run as partial' do
      stub_proxy_mate('dou', [])
      events = capture_logged_events

      described_class.new(sources: [ source_djinni, source_dou ]).call

      expect(source_djinni.vacancies.count).to eq(15)
      expect(events.select { |e| e['event'] == 'vacancy_sync_proxy_pool_ready' }).to contain_exactly(
        a_hash_including('source' => 'Djinni', 'level' => 'info'),
        a_hash_including('source' => 'Dou', 'alive' => 0, 'with_clearance' => 0, 'level' => 'warn')
      )
      expect(events.find { |e| e['event'] == 'vacancy_sync_finished' })
        .to include('result' => 'partial', 'sources_ok' => 1, 'sources_failed' => 1, 'level' => 'error')
    end

    it 'raises when no source can run, still reporting the failed run' do
      stub_proxy_mate('djinni', [])
      stub_proxy_mate('dou', [])
      events = capture_logged_events

      expect { described_class.new(sources: [ source_djinni, source_dou ]).call }
        .to raise_error(described_class::NoProxiesError)
      expect(events.find { |e| e['event'] == 'vacancy_sync_finished' }).to include(
        'result' => 'failed', 'sources_ok' => 0, 'sources_failed' => 2,
        'error_class' => described_class::NoProxiesError.name
      )
    end
  end

  describe 'when ProxyMate cannot hand out proxies' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let(:operation) { described_class.new(sources: [ source_djinni ]) }

    def pool_event(events)
      events.find { |e| e['event'] == 'vacancy_sync_proxy_pool_ready' }
    end

    it 'reports a rejected API key on the source and fails the run without scraping' do
      stub_request(:post, proxy_mate_batch_url('djinni')).to_return(
        status: 401, headers: { 'Content-Type' => 'application/json' },
        body: { error: 'unauthorized', message: 'Missing or invalid API key (Authorization: Bearer <key>)' }.to_json
      )
      events = capture_logged_events

      expect { operation.call }.to raise_error(described_class::NoProxiesError)
      expect(pool_event(events)).to include(
        'source' => 'Djinni', 'alive' => 0, 'level' => 'error',
        'error_class' => ApplyMate::Client::ProxyMate::ResponseError.name,
        'error' => a_string_including('401 unauthorized')
      )
      expect(events.find { |e| e['event'] == 'vacancy_sync_finished' }).to include('result' => 'failed')
      expect(a_request(:get, /djinni\.co/)).not_to have_been_made
    end

    it 'reports an unreachable ProxyMate on the source' do
      stub_request(:post, proxy_mate_batch_url('djinni')).to_timeout
      events = capture_logged_events

      expect { operation.call }.to raise_error(described_class::NoProxiesError)
      expect(pool_event(events)).to include('level' => 'error', 'error_class' => ApplyMate::Client::ProxyMate::RequestError.name)
    end

    it 'reports missing configuration without calling anyone' do
      ENV['PROXY_MATE_URL'] = ''
      events = capture_logged_events

      expect { operation.call }.to raise_error(described_class::NoProxiesError)
      expect(pool_event(events)).to include('level' => 'error', 'error_class' => ApplyMate::Client::ProxyMate::ConfigurationError.name,
                                            'error' => a_string_including('PROXY_MATE_URL'))
      expect(a_request(:post, proxy_mate_batch_url('djinni'))).not_to have_been_made
    end
  end

  describe 'when the only proxy is dead' do
    let!(:source_djinni) { create(:source, name: 'Djinni', base_url: 'https://djinni.co', scraper: 'ApplyMate::Scraper::Djinni') }
    let(:operation) { described_class.new(sources: [ source_djinni ]) }

    before do
      # Every request fails with a proxy-dead status, so the scraper raises DeadProxyError.
      allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get)
        .and_return(ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 503, ''))
    end

    it 'reports the failed source and the failed run to Grafana' do
      events = capture_logged_events

      operation.call

      listing = events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }
      # MAX_EMPTY_ROUNDS rounds, the proxy dying once in each
      expect(listing).to include('result' => 'failed', 'level' => 'error', 'source' => 'Djinni',
                                 'error_class' => described_class::NoProxiesError.name,
                                 'dead_proxies' => 2, 'failed_requests' => 2, 'pages' => 0, 'proxy_rounds' => 2)
      expect(listing).not_to have_key('new_vacancies')
      expect(events.find { |e| e['event'] == 'vacancy_sync_finished' })
        .to include('result' => 'failed', 'level' => 'error', 'sources_ok' => 0, 'sources_failed' => 1)
    end

    it 'drops the proxy, refills in the same session, brings it back for one more round, then stops' do
      events = capture_logged_events

      operation.call

      proxy_session = "applymate-#{events.first['session_id']}-#{source_djinni.id}"
      batches = proxy_mate_bodies(:post, proxy_mate_batch_url('djinni'))
      # seed, then one refill per round that ends it (nothing new, remaining: 0)
      expect(batches.map { |body| body.values_at('limit', 'session_id') })
        .to eq([ [ 1000, proxy_session ], [ 300, proxy_session ], [ 300, proxy_session ] ])
      expect(batches).to all(satisfy { |body| !body.key?('exclude_ids') })
      expect(events.select { |e| e['event'] == 'vacancy_sync_proxy_round_started' })
        .to contain_exactly(a_hash_including('source' => 'Djinni', 'round' => 2, 'proxies' => 1, 'session_id' => events.first['session_id']))
      expect(events.map { |e| e['event'] }).not_to include('vacancy_sync_proxy_refill_failed')
    end

    it 'never reports anything back to ProxyMate' do
      operation.call

      expect(a_request(:any, %r{\A#{Regexp.escape(ProxyMateSupport::URL)}/api/v1/(?!meta\z|sites/djinni/proxies/batch\z)}))
        .not_to have_been_made
    end

    # Termination: an empty pool whose refills keep failing must end the source, not spin.
    it 'stops the source after MAX_REFILL_FAILURES failed refills in a row' do
      stub_request(:post, proxy_mate_batch_url('djinni'))
        .to_return(proxy_mate_response([ proxy_mate_row(1) ]), { status: 503, body: 'Service Unavailable' })
      events = capture_logged_events

      operation.call

      # MAX_REFILL_FAILURES per round, MAX_EMPTY_ROUNDS rounds: the count runs on until a refill works
      failures = events.select { |e| e['event'] == 'vacancy_sync_proxy_refill_failed' }
      expect(failures.map { |e| e['failures'] }).to eq([ 1, 2, 3, 4, 5, 6 ])
      expect(failures.first).to include('source' => 'Djinni', 'alive' => 0, 'level' => 'warn',
                                        'error_class' => ApplyMate::Client::ProxyMate::ResponseError.name)
      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' })
        .to include('result' => 'failed', 'error_class' => described_class::NoProxiesError.name)
    end

    # Unexpected (non-proxy) errors are not successful uses, so the rounds end too.
    it 'stops the source when every request ends in an unexpected error' do
      stub_const('Vacancy::Operation::SyncVacancies::ProxyPool::MAX_USES', 3)
      allow_any_instance_of(ApplyMate::Scraper::Djinni).to receive(:fetch_listing).and_raise(NoMethodError, 'markup changed')
      events = capture_logged_events

      operation.call

      expect(events.find { |e| e['event'] == 'vacancy_sync_listing_finished' }).to include(
        'result' => 'failed', 'error_class' => described_class::NoProxiesError.name, 'proxy_rounds' => 2,
        'requests' => 6, 'dead_proxies' => 0, 'errors' => 'NoMethodError×6 (markup changed)'
      )
    end

    context 'when the refill brings a working proxy' do
      before do
        stub_request(:post, proxy_mate_batch_url('djinni'))
          .to_return(proxy_mate_response([ proxy_mate_row(1) ]), proxy_mate_response([ proxy_mate_row(2) ]), proxy_mate_response([]))
        allow_any_instance_of(ApplyMate::Client::ImpersonateHttp).to receive(:get) do |client, url|
          next ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 503, url) if client.instance_variable_get(:@proxy).include?('10.0.0.2')
          next ApplyMate::Client::ImpersonateHttp::Response.new(file_fixture('djinni/list/vacancies_page.html').read, {}, 200, url) if url.include?('page=1')

          ApplyMate::Client::ImpersonateHttp::Response.new('', {}, 200, ApplyMate::Scraper::Djinni::JOB_LIST_URL)
        end
      end

      it 'carries on with the new proxy' do
        operation.call

        expect(source_djinni.vacancies.count).to eq(15)
      end
    end
  end
end
