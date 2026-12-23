# frozen_string_literal: true

require 'rails_helper'

# A filter of hundreds of tags: Puma answers 400 to any query string over 10 KB, which the test
# server does not enforce here — so these examples check the length of every address the page
# offers (features/user_stories/vacancy/long_filter.feature goes through a real Puma).
RSpec.describe 'A search filter too long for a URL', type: :request do
  include_context 'with elasticsearch index'

  let(:max_query)    { 10.kilobytes }
  let(:user)         { create(:user) }
  let(:headers)      { { 'Authorization' => "Bearer #{user.api_tokens.create!.token}" } }
  let(:turbo)        { headers.merge('Turbo-Frame' => 'vacancy-search', 'Accept' => 'text/vnd.turbo-stream.html, text/html') }
  let(:include_tags) { [ 'ruby', *(1..75).map { |n| "wanted technology #{n}" } ] }
  let(:include_ops)  { [ 'or' ] * 75 }
  let(:exclude_tags) { (1..121).map { |n| "applicants based only in country #{n}" } }
  let!(:preset)      { create(:saved_filter, user:, name: 'Huge', include_tags:, include_ops:, exclude_tags:) }

  # What turbo-form sends: every tag, op and cross of the bar.
  let(:form) do
    { include_tags:, exclude_tags:, saved_filter_id: preset.hashid,
      include_ops:        include_ops.each_with_index.to_h { |op, index| [ index.to_s, op ] },
      include_delete_tag: include_tags.each_index.to_h { |index| [ index.to_s, '0' ] },
      exclude_delete_tag: exclude_tags.each_index.to_h { |index| [ index.to_s, index.zero? ? '1' : '0' ] } }
  end

  before do
    source = create(:source)
    (WillPaginate.per_page + 1).times { |n| create(:vacancy, source:, title: "Ruby Developer #{n}").__elasticsearch__.index_document }
    Vacancy.__elasticsearch__.refresh_index!
  end

  def tags_on_page(html, name)
    Nokogiri::HTML(html).css(%(input[name="#{name}[]"])).pluck('value')
  end

  def link(html, selector)
    Nokogiri::HTML(html).at_css(selector)['href']
  end

  it 'removes a tag and names a short address that shows the same state' do
    expect(form.to_query.bytesize).to be > max_query
    post '/vacancies/search', params: form, headers: turbo

    expect(response).to have_http_status(:ok)
    expect(tags_on_page(response.body, 'exclude_tags')).to eq(exclude_tags.drop(1))

    address = response.headers['Content-Location']
    expect(address.bytesize).to be < max_query

    get address, headers: headers
    expect(tags_on_page(response.body, 'include_tags')).to eq(include_tags)
    expect(tags_on_page(response.body, 'exclude_tags')).to eq(exclude_tags.drop(1))
    expect(response.body).to include(preset.hashid)
  end

  it 'opens the preset from its pill' do
    get '/vacancies', headers: headers
    pill = link(response.body, %([data-test-id="saved-filter-pills"] [data-model-id="#{preset.id}"] a))
    expect(pill.bytesize).to be < max_query

    get pill, headers: headers
    expect(tags_on_page(response.body, 'include_tags')).to eq(include_tags)
    expect(user.reload.default_saved_filter).to eq(preset)
  end

  it 'keeps the filter on the next page after a posted search' do
    post '/vacancies/search', params: form, headers: turbo
    next_page = link(response.body, 'nav a[href*="page=2"]')
    expect(next_page.bytesize).to be < max_query

    get next_page, headers: headers
    expect(tags_on_page(response.body, 'exclude_tags')).to eq(exclude_tags.drop(1))
    expect(Nokogiri::HTML(response.body).at_css('[aria-current="page"]').text).to eq('2')
  end

  it 'carries the filter into the "save as new" modal' do
    post '/vacancies/search', params: form, headers: turbo
    save_new = link(response.body, 'a[href^="/saved_filters/new"]')
    expect(save_new.bytesize).to be < max_query

    get save_new, headers: turbo.except('Turbo-Frame')
    expect(tags_on_page(response.body, 'saved_filter[exclude_tags]')).to eq(exclude_tags.drop(1))
  end

  it 'answers 400 to a damaged link' do
    get '/vacancies', params: { packed_search: 'broken' }, headers: headers

    expect(response).to have_http_status(:bad_request)
  end
end
