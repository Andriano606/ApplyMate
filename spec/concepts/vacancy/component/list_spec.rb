require 'rails_helper'

RSpec.describe Vacancy::Component::List, type: :component do
  def render_page(page, total_entries)
    with_request_url('/') { render_inline(described_class.new(vacancies: WillPaginate::Collection.new(page, 15, total_entries))) }
  end

  def linked_pages
    page.all('a[href*="page="]').map { |link| link[:href][/page=(\d+)/, 1].to_i }
  end

  # 95 000 vacancies are 6334 pages of 15, but Elasticsearch serves only the first MAX_RESULT_WINDOW.
  it 'links no page deeper than Elasticsearch can serve' do
    last = Vacancy::Operation::Search.last_reachable_page(15)

    render_page(1, 95_000)

    expect(linked_pages.max).to eq(last)
  end

  it 'links every page when they are all reachable' do
    render_page(1, 150)

    expect(linked_pages.max).to eq(10)
  end
end
