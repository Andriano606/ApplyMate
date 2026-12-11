require 'rails_helper'

RSpec.describe ApplyMate::Scraper::RobotaUa do
  let(:source)  { create(:source, name: 'Robota.ua', base_url: 'https://robota.ua/', scraper: described_class.name) }
  let(:client)  { instance_double(ApplyMate::Client::ImpersonateHttp) }
  let(:scraper) { described_class.new(source, client) }
  let(:blocked) { '<!DOCTYPE html><html><body>Please verify you are human</body></html>' }

  # Answers every GraphQL request with `answer`; the requests sent are kept in @requests.
  def respond(answer, status: 200)
    @requests = []
    allow(client).to receive(:post) do |url, body:, headers:|
      @requests << JSON.parse(body)
      expect(url).to eq(described_class::GRAPHQL_URL)
      expect(headers).to eq('Content-Type' => 'application/json')
      ApplyMate::Client::ImpersonateHttp::Response.new(answer, {}, status, url)
    end
  end

  it 'asks ProxyMate for the proxies checked on robota.ua and lists its pages; the listing carries the description' do
    expect(described_class.proxy_site).to eq('robota')
    expect(described_class.lists_pages?).to be(true)
    expect(described_class.fetches_description?).to be(false)
    expect(described_class.listing_url(source)).to eq('https://robota.ua/zapros/ukraine')
  end

  describe '#list_pages' do
    # Fixture: Retail (25) 13 134, branch 46 57, Defence of Ukraine (48) 18 978, branch 99 none.
    it "reads every branch's search pages, a little past its vacancy count, skipping branches without vacancies" do
      respond(file_fixture('robota_ua/facets.json').read)

      pages = scraper.list_pages

      expect(pages.group_by { |key| key.split(':').first }.transform_values(&:size)).to eq('25' => 138, '46' => 1, '48' => 200)
      expect(pages.first(2)).to eq(%w[25:0 25:1])
      expect(@requests.sole).to eq('query' => described_class::FACETS_QUERY, 'variables' => { 'filter' => described_class::FILTER.as_json })
    end

    it 'never reads a branch past the offset the search stops answering at' do
      respond({ data: { publishedVacanciesFacets: { branchesFacets: [ { count: 200_000, branch: { id: '1' } } ] } } }.to_json)

      expect(scraper.list_pages.size).to eq(described_class::MAX_BRANCH_PAGES)
    end

    it 'treats a page that is not JSON as a blocked proxy' do
      respond(blocked)

      expect { scraper.list_pages }.to raise_error(described_class::DeadProxyError, 'non-JSON response (proxy blocked)')
    end

    it 'treats facets without vacancies as a blocked proxy' do
      respond({ data: { publishedVacanciesFacets: { branchesFacets: [ { count: 0, branch: { id: '1' } } ] } } }.to_json)

      expect { scraper.list_pages }.to raise_error(described_class::DeadProxyError, 'no branches with vacancies (proxy blocked)')
    end
  end

  describe '#fetch_listing' do
    let(:listing) { scraper.fetch_listing(page: '25:3') }

    before { respond(file_fixture('robota_ua/vacancies.json').read) }

    it 'reads one search page of the branch, by date' do
      listing

      expect(@requests.sole['variables']).to eq(
        'filter'     => described_class::FILTER.merge(branchIds: [ '25' ]).as_json,
        'pagination' => { 'page' => 3, 'count' => 100 }
      )
      expect(@requests.sole['query']).to include('sort: BY_DATE')
    end

    it 'takes the vacancy with its company and full description' do
      expect(listing.map(&:external_id)).to eq(%w[10471956 11430419])
      expect(listing.first.to_h.except(:description, :description_html)).to eq(
        source_id:        source.id,
        title:            'Адміністратор залу (ніч)',
        url:              'https://robota.ua/company6883943/vacancy10471956',
        company_name:     "Делікат, сім'я магазинів",
        company_icon_url: 'https://company-logo-frankfurt.rabota.ua/6883943_20220921144703.png',
        external_id:      '10471956'
      )
    end

    it 'keeps the description markup without the empty head, led by salary, city and address' do
      vacancy = listing.first

      expect(vacancy.description_html)
        .to start_with('<p>27 000–33 700 грн · додатковий бонус до + 18 000 · Черкаси · бульвар Шевченка 114</p><p><strong>')
      expect(vacancy.description_html).to include('<li>Впевнено володієте комп’ютером')
      expect(vacancy.description_html).not_to include('<head', 'style=')
      expect(vacancy.description).to eq(described_class.to_plain_text(vacancy.description_html))
    end

    it 'links an anonymous employer under company 0, without a logo, and leads its description with the city alone' do
      anonymous = listing.last

      expect(anonymous).to have_attributes(url: 'https://robota.ua/company0/vacancy11430419', company_name: nil, company_icon_url: nil)
      expect(anonymous.description_html).to start_with('<p>Київ</p><p>Ми зростаємо')
    end
  end

  describe '#fetch_listing answers' do
    def search(total, items = [])
      { data: { publishedVacancies: { totalCount: total, items: items } } }.to_json
    end

    it 'answers nil past the last page of the branch' do
      respond(search(300))

      expect(scraper.fetch_listing(page: '25:3')).to be_nil
    end

    it 'treats an empty page the branch count says has vacancies as a throttled proxy' do
      respond(search(301))

      expect { scraper.fetch_listing(page: '25:3') }
        .to raise_error(described_class::DeadProxyError, 'empty page inside the result (proxy rate-limited)')
    end

    it 'treats a GraphQL error without data as a dead proxy' do
      respond({ errors: [ { message: 'all shards failed' } ] }.to_json, status: 400)

      expect { scraper.fetch_listing(page: '25:3') }.to raise_error(described_class::DeadProxyError, 'no data in the answer (HTTP 400)')
    end

    it 'treats a Cloudflare challenge as a dead proxy' do
      respond('<html><head><title>Just a moment...</title></head></html>', status: 403)

      expect { scraper.fetch_listing(page: '25:3') }.to raise_error(described_class::DeadProxyError, 'HTTP 403 Cloudflare')
    end
  end
end
