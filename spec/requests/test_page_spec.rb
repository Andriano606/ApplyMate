# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Static test page', type: :request do
  it 'links back to the home page' do
    get '/test.html'

    link = Nokogiri::HTML(response.body).at_css('main p + a.home-link')
    expect(link&.text).to eq('На головну')
    expect(link['href']).to eq(root_path)
  end
end
