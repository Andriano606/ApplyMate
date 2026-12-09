require 'rails_helper'

RSpec.describe ApplyMate::Scraper::WeWorkRemotely do
  let(:source)   { create(:source, name: 'We Work Remotely', base_url: 'https://weworkremotely.com/', scraper: described_class.name) }
  let(:client)   { instance_double(ApplyMate::Client::ImpersonateHttp) }
  let(:scraper)  { described_class.new(source, client) }
  let(:category) { 'remote-back-end-programming-jobs' }
  let(:url)      { "https://weworkremotely.com/categories/#{category}.rss" }

  def respond(body, status: 200)
    allow(client).to receive(:get).with(url).and_return(ApplyMate::Client::ImpersonateHttp::Response.new(body, {}, status, url))
  end

  it 'asks ProxyMate for the proxies checked on We Work Remotely and reads its pages from the site' do
    expect(described_class.proxy_site).to eq('we-work-remotely')
    expect(described_class.lists_pages?).to be(true)
    expect(described_class.fetches_description?).to be(false)
  end

  describe '#list_pages' do
    let(:url) { described_class::CATEGORY_URL }

    it 'reads every category from the navigation, without the RSS links' do
      respond(file_fixture('we_work_remotely/category_page.html').read)

      expect(scraper.list_pages).to match_array(%w[
        remote-back-end-programming-jobs remote-full-stack-programming-jobs remote-front-end-programming-jobs
        remote-devops-sysadmin-jobs remote-product-jobs remote-design-jobs remote-ux-ui-design-jobs
        remote-product-design-jobs remote-customer-support-jobs remote-sales-and-marketing-jobs
        remote-management-and-finance-jobs all-other-remote-jobs
      ])
    end

    it 'treats a page without category links as a blocked proxy' do
      respond('<!DOCTYPE html><html><body>Please verify you are human</body></html>')

      expect { scraper.list_pages }.to raise_error(described_class::DeadProxyError, 'no category links (proxy blocked)')
    end
  end

  describe 'a category feed' do
    before { respond(file_fixture('we_work_remotely/feed.rss').read) }

    let(:listing) { scraper.fetch_listing(page: category) }

    it 'takes the job slug as the external id' do
      expect(listing.map(&:external_id)).to eq(%w[
        upstart-senior-software-engineer-lifecycle
        sezzle-senior-software-engineer-mexico
        gitlab-engineering-manager-sscs-supply-chain
      ])
    end

    it 'splits "Company: Title" on the first colon only' do
      expect(listing.last).to have_attributes(
        company_name: 'GitLab',
        title:        'Engineering Manager, SSCS: Supply Chain',
        url:          'https://weworkremotely.com/remote-jobs/gitlab-engineering-manager-sscs-supply-chain',
        source_id:    source.id
      )
      expect(listing.last.company_icon_url).to start_with('https://wwr-pro.s3.amazonaws.com/logos/')
    end

    it 'keeps the description markup without the logo, led by category, region, country and type' do
      sezzle = listing.second

      expect(sezzle.description_html).to start_with('<p>Back-End Programming · Anywhere in the World · 🇲🇽 Mexico · Full-Time</p>')
      expect(sezzle.description_html).not_to include('<img')
      expect(sezzle.description_html).to include('<strong>Headquarters:</strong>')
      expect(sezzle.description).to eq(described_class.to_plain_text(sezzle.description_html))
    end
  end

  it 'answers nil for a category whose feed has no items' do
    respond('<?xml version="1.0"?><rss version="2.0"><channel><title>WWR</title></channel></rss>')

    expect(scraper.fetch_listing(page: category)).to be_nil
  end

  it 'treats a 200 that is not a feed as a blocked proxy' do
    respond('<!DOCTYPE html><html><body>Please verify you are human</body></html>')

    expect { scraper.fetch_listing(page: category) }.to raise_error(described_class::DeadProxyError, 'not an RSS feed (proxy blocked)')
  end

  it 'treats a Cloudflare challenge as a dead proxy' do
    respond('<html><head><title>Just a moment...</title></head></html>', status: 403)

    expect { scraper.fetch_listing(page: category) }.to raise_error(described_class::DeadProxyError, 'HTTP 403 Cloudflare')
  end
end
