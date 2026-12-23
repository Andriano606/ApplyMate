# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Operation::RebuildSearchIndex, type: :operation do
  include_context 'with elasticsearch index'

  let(:es)     { Vacancy.__elasticsearch__ }
  let(:client) { es.client }
  let(:index)  { Vacancy.index_name }
  let(:temp)   { "#{index}#{described_class::TEMP_SUFFIX}" }
  let(:source) { create(:source) }

  # An index as the old mapping built it: title with a keyword subfield nothing uses.
  before do
    stub_const("#{described_class}::POLL_INTERVAL", 0.1)
    es.delete_index!(index:)
    client.indices.create(index:, body: { mappings: { properties: {
      title: { type: 'text', fields: { keyword: { type: 'keyword' } } }, description: { type: 'text' },
      company_name: { type: 'text' }, vacancy_id: { type: 'integer' }, source_id: { type: 'integer' }
    } } })
    create_list(:vacancy, 3, source:, title: 'Rails developer').each { |v| v.__elasticsearch__.index_document }
    es.refresh_index!
  end

  after { es.delete_index!(index: temp) if client.indices.exists?(index: temp) }

  it 'rebuilds the index with the current mapping, keeping every document and dropping the temporary copy' do
    expect(Vacancy::BankCache).to receive(:expire!).once
    expect(described_class.call.model).to eq(3)

    title = client.indices.get_mapping(index:).dig(index, 'mappings', 'properties', 'title')
    expect(title).to eq('type' => 'text', 'analyzer' => 'standard')
    expect(Vacancy.search(query: { match: { title: 'rails' } }).results.total).to eq(3)
    expect(client.indices.exists?(index: temp)).to be(false)
  end

  # A copy that loses documents stops the run before anything else is deleted: here the copy
  # back fails, so the temporary index still holds them all.
  it 'stops with the temporary index intact when a copy loses documents' do
    calls = 0
    allow(client).to receive(:reindex).and_wrap_original do |original, **args|
      calls += 1
      args = args.deep_merge(body: { source: { query: { match_none: {} } } }) if calls > 1
      original.call(**args)
    end

    expect { described_class.call }.to raise_error(described_class::CountMismatchError, /_rebuild → .*: 0 of 3 documents/)
    expect(client.count(index: temp)['count']).to eq(3)
  end
end
