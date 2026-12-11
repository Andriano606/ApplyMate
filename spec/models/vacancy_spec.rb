# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy, type: :model do
  include_context 'with elasticsearch index'

  after do
    Elasticsearch::Model.client.delete_by_query(index: described_class.index_name, body: { query: { match_all: {} } }, refresh: true)
  end

  # A keyword term may not exceed 32 766 bytes: such a description used to fail the whole
  # document, so the vacancy never reached search.
  it 'indexes a vacancy whose description is longer than a keyword term may be' do
    vacancy = create(:vacancy, source: create(:source), description: "Київ #{'опис вакансії ' * 3000}") # ≈ 76 000 bytes

    vacancy.__elasticsearch__.index_document
    described_class.__elasticsearch__.refresh_index!

    expect(described_class.search(query: { match: { description: 'Київ' } }).results.map(&:id)).to eq([ vacancy.id.to_s ])
  end
end
