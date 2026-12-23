# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Admin::Source::Operation::Destroy, type: :operation do
  include_context 'with elasticsearch index'
  include_context 'with memory cache'

  let(:current_user) { create(:user, admin: true) }
  let(:source)       { create(:source) }

  it 'deletes the source with its vacancies and what was cached about them' do
    create(:vacancy, source:)
    totals = -> { Vacancy::Operation::CountBySource.call.model }
    expect(totals.call).to eq(source.id => 1)

    expect(described_class.call(params: { id: source.id }, current_user:)).to be_success

    expect(totals.call).to eq({})
  end
end
