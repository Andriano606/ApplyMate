# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Operation::WarmBankCache, type: :operation do
  include_context 'with elasticsearch index'
  include_context 'with memory cache'

  let(:user)   { create(:user) }
  let(:client) { Elasticsearch::Model.client }

  def preset_for(user, tag)
    create(:saved_filter, user:, include_tags: [ tag ], include_ops: [], exclude_tags: %w[junior])
      .tap { |filter| user.update!(default_saved_filter: filter) }
  end

  before do
    create(:vacancy, source: create(:source), title: 'Rails Developer').__elasticsearch__.index_document
    Vacancy.__elasticsearch__.refresh_index!
    preset_for(user, 'rails')
  end

  it 'leaves nothing to ask Elasticsearch or count when the home page is opened' do
    expect(described_class.call.model).to eq(2)

    expect(client).not_to receive(:search)
    expect(client).not_to receive(:msearch)
    expect(Vacancy).not_to receive(:group)

    params = ActionController::Parameters.new(controller: 'home', action: 'index')
    home   = Home::Operation::Index.call(params:, current_user: user.reload).model
    expect(home.vacancies.map(&:title)).to eq([ 'Rails Developer' ])
    guest_home = Home::Operation::Index.call(params: ActionController::Parameters.new, current_user: nil).model
    expect(guest_home.vacancies.total_entries).to eq(1)

    pills = SavedFilter::Operation::Counts.call(saved_filters: user.saved_filters.order(:name)).model
    expect(pills).to eq(home.saved_filter.id => 1)
    expect(Vacancy::Operation::CountBySource.call.model.values).to eq([ 1 ])
  end

  it 'goes on to the other users when Elasticsearch refuses one preset' do
    preset_for(create(:user), 'refused')
    allow(client).to receive(:search).and_wrap_original do |search, *args|
      raise Elastic::Transport::Transport::Errors::BadRequest, 'too many clauses' if args.to_json.include?('refused')

      search.call(*args)
    end

    expect(described_class.call.model).to eq(2)
  end

  it 'stops when Elasticsearch is down' do
    allow(client).to receive(:search).and_raise(Faraday::ConnectionFailed, 'down')

    expect { described_class.call }.to raise_error(Faraday::ConnectionFailed)
  end
end
