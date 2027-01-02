require 'rails_helper'

RSpec.describe 'Unknown address', type: :request do
  # The test environment shows the debug page; production serves public/404.html.
  before do
    allow(Rails.application).to receive(:env_config)
      .and_wrap_original { |original| original.call.merge('action_dispatch.show_detailed_exceptions' => false) }
    get '/nope'
  end

  let(:html) { Nokogiri::HTML(response.body) }

  it 'answers 404 in Ukrainian' do
    expect(response).to have_http_status(:not_found)
    expect(html.at_css('html')['lang']).to eq('uk')
    expect(html.at_css('title').text).to include('Такої сторінки немає')
    expect(html.at_css('h1').text).to eq('Такої сторінки немає')
  end

  it 'leads back to the vacancies' do
    expect(html.at_css('main a[href="/"]').text).to eq('До вакансій')
    expect(html.at_css('header a[href="/"]').text).to eq('ApplyMate')
  end

  it 'stays out of search engines' do
    expect(html.at_css('meta[name="robots"]')['content']).to eq('noindex, nofollow')
  end
end
