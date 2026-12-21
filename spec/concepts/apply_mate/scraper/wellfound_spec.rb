require 'rails_helper'

RSpec.describe ApplyMate::Scraper::Wellfound do
  let(:source)  { create(:source, name: 'Wellfound', base_url: 'https://wellfound.com/', scraper: described_class.name) }
  let(:client)  { instance_double(ApplyMate::Client::ImpersonateHttp) }
  let(:scraper) { described_class.new(source, client) }

  def respond(url, fixture: nil, body: nil, status: 200)
    body ||= file_fixture("wellfound/#{fixture}.html").read
    allow(client).to receive(:get).with(url).and_return(ApplyMate::Client::ImpersonateHttp::Response.new(body, {}, status, url))
  end

  def directory(letter, number)
    described_class::DirectoryPage.new(letter:, number:)
  end

  def company(slug, number)
    described_class::CompanyPage.new(slug:, number:)
  end

  it 'asks ProxyMate for wellfound proxies, discovers its pages while scraping and reads descriptions from job pages' do
    expect(described_class.proxy_site).to eq('wellfound')
    expect(described_class.discovers_pages?).to be(true)
    expect(described_class.lists_pages?).to be(true)
    expect(described_class.fetches_description?).to be(true)
    expect(described_class.max_pages).to eq(30_000)
    expect(described_class.listing_url(source)).to eq('https://wellfound.com/jobs')
  end

  it 'calls directory pages critical: each hides ~200 companies' do
    expect(described_class.critical_page?(directory('a', 2))).to be(true)
    expect(described_class.critical_page?(company('checkr', 1))).to be(false)
  end

  describe '#list_pages' do
    it 'starts at page 1 of every letter the directory links' do
      respond(described_class::DIRECTORY_URL, fixture: 'directory_index')

      expect(scraper.list_pages).to eq(('a'..'z').map { |letter| directory(letter, 1) })
    end

    it 'treats a page without letter links as a blocked proxy' do
      respond(described_class::DIRECTORY_URL, body: '<html><body>Please wait</body></html>')

      expect { scraper.list_pages }.to raise_error(described_class::DeadProxyError, 'no directory letters (proxy blocked)')
    end
  end

  describe 'a directory page' do
    let(:url) { 'https://wellfound.com/browse/startups-hiring/name/a' }

    it "links page 1 of each listed company and the letter's other pages, with no vacancies of its own" do
      respond(url, fixture: 'directory_letter_page')

      listing = scraper.fetch_listing(page: directory('a', 1))

      companies = listing.pages.grep(described_class::CompanyPage)
      expect(listing.vacancies).to eq([])
      expect(companies.size).to eq(201)
      expect(companies).to all(have_attributes(number: 1))
      expect(companies.first).to eq(company('a-different-world-preschool-daycare', 1))
      expect(listing.pages.grep(described_class::DirectoryPage)).to eq((2..7).map { |number| directory('a', number) })
    end

    it "reads the letter's last page" do
      respond("#{url}?page=7", fixture: 'directory_letter_last_page')

      listing = scraper.fetch_listing(page: directory('a', 7))

      expect(listing.pages.grep(described_class::CompanyPage).size).to eq(16)
    end

    # Wellfound fills a page past the letter's end with unrelated companies.
    it 'takes nothing from a page past the last one' do
      respond("#{url}?page=99", fixture: 'directory_letter_out_of_range')

      expect(scraper.fetch_listing(page: directory('a', 99))).to eq(described_class::Listing.new(vacancies: [], pages: []))
    end

    it 'treats a page that lists no company as a blocked proxy' do
      body = file_fixture('wellfound/directory_letter_page.html').read.sub(/"startups":\[[^\]]*\]/, '"startups":[]')
      respond(url, body:)

      expect { scraper.fetch_listing(page: directory('a', 1)) }.to raise_error(described_class::DeadProxyError, 'empty company directory page')
    end
  end

  describe 'a company page' do
    let(:url) { 'https://wellfound.com/company/checkr/jobs' }

    it "takes the 20 jobs of the paginated list only — not the preview's or other companies' — and links the other pages" do
      respond(url, fixture: 'company_jobs_page1')

      listing = scraper.fetch_listing(page: company('checkr', 1))

      expect(listing.vacancies.map(&:external_id)).to eq(%w[
        5243411 5243409 5243408 5243407 5243406 5236176 5206271 5177322 5177315 5177307
        5153961 5153960 5153959 5150947 5138159 5135482 5127279 5106062 5077922 5067491
      ])
      expect(listing.pages).to eq([ company('checkr', 2), company('checkr', 3) ])
    end

    it 'builds each vacancy from the job and its company, leaving the description to the detail pass' do
      respond(url, fixture: 'company_jobs_page1')

      vacancy = scraper.fetch_listing(page: company('checkr', 1)).vacancies.first

      expect(vacancy.to_h).to eq(
        source_id:        source.id,
        title:            'AV & Event Specialist II',
        url:              'https://wellfound.com/jobs/5243411-av-event-specialist-ii',
        company_name:     'Checkr',
        company_icon_url: 'https://photos.wellfound.com/startups/i/395014-2a2164ef6a8cd5954eb970228e62ce15-medium_jpg.jpg?buster=1692326450',
        external_id:      '5243411'
      )
    end

    # Page 3 carries the 10-job preview of page 1 in the same cache.
    it 'reads the last page without the preview jobs' do
      respond("#{url}?page=3", fixture: 'company_jobs_last_page')

      listing = scraper.fetch_listing(page: company('checkr', 3))

      expect(listing.vacancies.map(&:external_id)).to eq(%w[4597818 4589507 4505713 4470228 4391461 4265671 4265658 4157982])
    end

    # ?page=9 of a 3-page company redirects to page 3: its jobs belong to page 3's own key.
    it 'takes nothing from a page Wellfound redirected to another one' do
      respond("#{url}?page=9", fixture: 'company_jobs_out_of_range')

      expect(scraper.fetch_listing(page: company('checkr', 9))).to eq(described_class::Listing.new(vacancies: [], pages: []))
    end

    it "is empty for a company without live jobs, ignoring the related jobs on its page" do
      respond('https://wellfound.com/company/myspace/jobs', fixture: 'company_jobs_empty')

      expect(scraper.fetch_listing(page: company('myspace', 1))).to eq(described_class::Listing.new(vacancies: [], pages: []))
    end

    it 'is empty for a company that is gone (Wellfound 404)' do
      respond('https://wellfound.com/company/gone/jobs', fixture: 'company_not_found', status: 404)

      expect(scraper.fetch_listing(page: company('gone', 1))).to eq(described_class::Listing.new(vacancies: [], pages: []))
    end

    it 'treats a page whose data has no job list as a blocked proxy, never as an empty company' do
      respond(url, body: file_fixture('wellfound/company_jobs_page1.html').read.gsub('jobListingsConnection', 'jobListingsRenamed'))

      expect { scraper.fetch_listing(page: company('checkr', 1)) }
        .to raise_error(described_class::DeadProxyError, 'no job list (page data changed or blocked)')
    end

    it 'treats a page without Next.js data as a blocked proxy' do
      respond(url, body: '<!DOCTYPE html><html><head><title>Checkr</title></head><body></body></html>')

      expect { scraper.fetch_listing(page: company('checkr', 1)) }
        .to raise_error(described_class::DeadProxyError, 'HTTP 200 without page data (proxy blocked)')
    end

    # Wellfound's rate limit answers 429 (already dead), 403 or even 200 with this page.
    it 'treats the Security Check page as a dead proxy at any status' do
      [ 403, 200 ].each do |status|
        respond(url, fixture: 'security_check', status:)

        expect { scraper.fetch_listing(page: company('checkr', 1)) }
          .to raise_error(described_class::DeadProxyError, /\AHTTP #{status} (Cloudflare|Security Check)\z/)
      end
    end
  end

  describe '#fetch_description' do
    let(:url) { 'https://wellfound.com/jobs/3272257-software-engineer' }

    it "keeps the JobPosting's markup, led by location, employment type and salary" do
      respond(url, fixture: 'job_detail')

      html = scraper.fetch_description(url)

      expect(html).to start_with('<p>San Francisco · Full time · USD 130,000–210,000 / year</p><h3>About the role</h3>')
      expect(html).to include('<strong>tl;dr</strong>')
      expect(described_class.to_plain_text(html)).to include("We're looking for a world-class full-stack/backend engineer")
    end

    it 'says where a remote job may be done from' do
      remote_url = 'https://wellfound.com/jobs/5206271-public-sector-account-executive'
      respond(remote_url, fixture: 'job_detail_remote')

      expect(scraper.fetch_description(remote_url)).to start_with('<p>Remote (United States) · Full time · USD 229,000–324,000 / year</p>')
    end

    # Jobs Wellfound imports from big employers' career sites have no JSON-LD JobPosting.
    it "falls back to the page's #job-description when it has no JobPosting" do
      imported_url = 'https://wellfound.com/jobs/4766035-software-development-engineer-ii-lightsail'
      respond(imported_url, fixture: 'job_detail_without_posting')

      html = scraper.fetch_description(imported_url)

      expect(html).to start_with('<p>$143k – $194k · Seattle · 3 years of exp · Full Time</p><p><strong>Description</strong>')
      expect(described_class.to_plain_text(html)).to include('Amazon Lightsail makes AWS accessible to developers')
      expect(html).not_to include('class=')
    end

    it 'answers nil for a job that is gone' do
      respond(url, fixture: 'job_not_found', status: 404)

      expect(scraper.fetch_description(url)).to be_nil
    end

    it 'treats a page that is not Wellfound’s as a blocked proxy' do
      respond(url, body: '<html><head><title>Access</title></head><body>blocked</body></html>')

      expect { scraper.fetch_description(url) }.to raise_error(described_class::DeadProxyError, 'HTTP 200 not a Wellfound page (proxy blocked)')
    end

    it 'treats the Security Check page as a dead proxy' do
      respond(url, fixture: 'security_check', status: 200)

      expect { scraper.fetch_description(url) }.to raise_error(described_class::DeadProxyError, 'HTTP 200 Security Check')
    end
  end
end
