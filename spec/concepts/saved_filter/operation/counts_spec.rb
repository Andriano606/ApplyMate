# frozen_string_literal: true

require "rails_helper"

RSpec.describe SavedFilter::Operation::Counts, type: :operation do
  include_context "with elasticsearch index"

  after do
    Elasticsearch::Model.client.delete_by_query(
      index: Vacancy.index_name,
      body:  { query: { match_all: {} } },
      refresh: true
    )
  end

  let(:user)   { create(:user) }
  let(:source) { create(:source) }

  def preset(tag, exclude_tags: [])
    create(:saved_filter, user:, include_tags: [ tag ], include_ops: [], exclude_tags:)
  end

  def index_vacancy(title)
    create(:vacancy, source:, title:, company_name: "Corp", description: "role").tap do |v|
      v.__elasticsearch__.index_document
    end
  end

  it "counts the vacancies each preset matches, in one go" do
    embedded = preset("embedded")
    python   = preset("python", exclude_tags: %w[junior])
    empty    = preset("cobol")
    index_vacancy("Embedded Developer")
    index_vacancy("Embedded Engineer")
    index_vacancy("Python Developer")
    index_vacancy("Junior Python Developer")
    Vacancy.__elasticsearch__.refresh_index!

    counts = described_class.call(saved_filters: [ embedded, python, empty ]).model

    expect(counts).to eq(embedded.id => 2, python.id => 1, empty.id => 0)
  end

  context "with a cache" do
    include_context "with memory cache"

    it "asks Elasticsearch again only after a sync or an edit of a preset" do
      filter = preset("embedded")
      count  = -> { described_class.call(saved_filters: [ filter ]).model[filter.id] }
      expect(count.call).to eq(0)

      index_vacancy("Embedded Developer")
      Vacancy.__elasticsearch__.refresh_index!
      expect(count.call).to eq(0)
      Vacancy::BankCache.expire!
      expect(count.call).to eq(1)

      filter.update!(include_tags: [ "cobol" ])
      expect(count.call).to eq(0)
    end

    it "leaves out only the preset Elasticsearch refuses" do
      refused, embedded = preset("refused"), preset("embedded")
      answer = { "responses" => [ { "error" => { "reason" => "too many clauses" }, "status" => 400 },
                                  { "hits" => { "total" => { "value" => 3 } }, "status" => 200 } ] }
      expect(Elasticsearch::Model.client).to receive(:msearch).once.and_return(answer)

      2.times do
        expect(described_class.call(saved_filters: [ refused, embedded ]).model).to eq(embedded.id => 3)
      end
    end

    it "does not keep a zero for a preset whose own search failed" do
      filter = preset("embedded")
      failed = { "responses" => [ { "error" => { "type" => "search_phase_execution_exception" }, "status" => 503 } ] }
      allow(Elasticsearch::Model.client).to receive(:msearch).and_return(failed)
      expect(described_class.call(saved_filters: [ filter ]).model).to eq({})

      allow(Elasticsearch::Model.client).to receive(:msearch).and_call_original
      expect(described_class.call(saved_filters: [ filter ]).model).to eq(filter.id => 0)
    end
  end

  it "returns an empty hash when Elasticsearch fails" do
    allow(Elasticsearch::Model.client).to receive(:msearch).and_raise(StandardError, "down")

    expect(described_class.call(saved_filters: [ preset("embedded") ]).model).to eq({})
  end
end
