# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplicationController, type: :request do
  let(:headers) do
    { 'User-Agent' => "Mozilla/5.0 (iPhone; CPU iPhone OS #{safari_version.tr('.', '_')} like Mac OS X) " \
                      "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/#{safari_version} Mobile/15E148 Safari/604.1" }
  end

  context 'with Safari 16.4' do
    include_context 'with elasticsearch index'

    let(:safari_version) { '16.4' }

    it 'serves the home page' do
      get(root_path, headers:)

      expect(response).to have_http_status(:ok)
    end
  end

  context 'with Safari 16.3' do
    let(:safari_version) { '16.3' }

    it 'rejects the request' do
      get(root_path, headers:)

      expect(response).to have_http_status(:not_acceptable)
    end
  end
end
