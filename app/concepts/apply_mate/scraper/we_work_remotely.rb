# frozen_string_literal: true

# We Work Remotely. Category pages have no pagination — each lists every live vacancy of its
# category — and each category's RSS feed carries the same vacancies with the full
# description. So at the start of a run the scraper reads the category list from the site's
# navigation (#list_pages), and each "page" is then one category feed (#fetch_listing); there
# is no detail pass. A category WWR adds later is picked up on the next run. (The homepage's
# "jobs posted" counter is every job ever posted, not the live ones.)
class ApplyMate::Scraper::WeWorkRemotely < ApplyMate::Scraper::Base
  # The page ProxyMate checks proxies on; its navigation links every category.
  CATEGORY_URL = 'https://weworkremotely.com/categories/remote-back-end-programming-jobs'
  FEED_URL     = 'https://weworkremotely.com/categories/%s.rss'

  def self.proxy_site
    'we-work-remotely'
  end

  def self.lists_pages?
    true
  end

  def initialize(source, client)
    @source = source
    @client = client
  end

  # Category slugs from the navigation (`/categories/<slug>`; the `.rss` links are skipped).
  # None means the proxy got a block/captcha page — the real page always has them.
  def list_pages
    response = via_proxy { @client.get(CATEGORY_URL) }
    slugs    = Nokogiri::HTML(response.body.to_s).css('a[href^="/categories/"]').filter_map do |link|
      link['href'][%r{\A/categories/([a-z0-9-]+)\z}, 1]
    end
    raise DeadProxyError, 'no category links (proxy blocked)' if slugs.empty?

    slugs.uniq
  end

  # `page` is a category slug from #list_pages.
  def fetch_listing(page:)
    response = via_proxy { @client.get(format(FEED_URL, page)) }
    doc      = Nokogiri::XML(response.body.to_s)
    doc.remove_namespaces!
    # A block/captcha page answers 200 with HTML, not RSS — that is the proxy, not an empty
    # category. A real feed with no <item> is an empty category.
    raise DeadProxyError, 'not an RSS feed (proxy blocked)' if doc.at_xpath('/rss/channel').nil?

    items = doc.xpath('/rss/channel/item')
    return if items.empty?

    items.map { |item| extract_job_data(item) }
  end

  private

  def extract_job_data(item)
    # "Company: Title" — the title itself may contain colons, the company comes first.
    company_name, title = item.at_xpath('title')&.text.to_s.split(': ', 2).map(&:strip)
    company_name, title = nil, company_name if title.blank?

    url              = item.at_xpath('guid')&.text&.strip
    description_html = description_html(item)

    ApplyMate::Operation::Struct.new(
      source_id:        @source.id,
      title:,
      url:,
      description:      self.class.to_plain_text(description_html),
      description_html:,
      company_name:,
      company_icon_url: item.at_xpath('content')&.[]('url'),
      external_id:      url.to_s[%r{/remote-jobs/([^/?#]+)}, 1]
    )
  end

  # The feed's description is the vacancy body led by the company logo. The logo is dropped
  # (it is already the card icon); category / region / country / employment type, which live
  # in their own feed tags, are prepended as one line so they stay searchable.
  def description_html(item)
    body = Nokogiri::HTML::DocumentFragment.parse(item.at_xpath('description')&.text.to_s)
    logo = body.children.find(&:element?)
    logo.remove if logo&.name == 'img'

    info = %w[category region country type].filter_map { |tag| item.at_xpath(tag)&.text&.squish.presence }.join(' · ')
    [ info.presence && "<p>#{ERB::Util.html_escape(info)}</p>", content_html(body) ].compact.join
  end
end
