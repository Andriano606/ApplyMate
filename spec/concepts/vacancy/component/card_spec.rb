require 'rails_helper'

RSpec.describe Vacancy::Component::Card, type: :component do
  let(:vacancy) { create(:vacancy, source: create(:source), title: 'Rails Developer') }

  it 'links the title to the vacancy page, out of the list frame' do
    page = with_request_url('/') { render_inline(described_class.new(vacancy:)) }
    link = page.at_css('h3 a')

    expect(link&.text).to eq('Rails Developer')
    expect(link[:href]).to eq(Rails.application.routes.url_helpers.vacancy_path(vacancy))
    expect(link['data-turbo-frame']).to eq('_top')
  end
end
