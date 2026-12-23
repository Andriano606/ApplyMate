# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::BankCache do
  include_context 'with memory cache'

  let(:index) { Vacancy.__elasticsearch__ }

  before { allow(index).to receive(:refresh_index!) }

  it 'computes an entry once until the bank changes' do
    values = [ 1, 2 ].each
    read   = -> { described_class.fetch('key') { values.next } }

    expect([ read.call, read.call ]).to eq([ 1, 1 ])
    described_class.expire!
    expect([ read.call, read.call ]).to eq([ 2, 2 ])
  end

  it 'does not keep a result under the new version when the bank changed while it was computed' do
    described_class.fetch('key') do
      described_class.expire!
      'old bank'
    end

    expect(described_class.fetch('key') { 'new bank' }).to eq('new bank')
  end

  it 'refreshes the index before replacing the version, so no search caches the old results under it' do
    described_class.fetch('key') { 'old bank' }
    seen = nil
    allow(index).to receive(:refresh_index!) { seen = described_class.fetch('key') { 'recomputed' } }

    described_class.expire!

    expect(seen).to eq('old bank')
  end

  it 'replaces the version even when Elasticsearch is down' do
    described_class.fetch('key') { 'old bank' }
    allow(index).to receive(:refresh_index!).and_raise(StandardError, 'down')

    described_class.expire!

    expect(described_class.fetch('key') { 'new bank' }).to eq('new bank')
  end

  it 'does not fail its caller when the cache store is down' do
    allow(Rails.cache).to receive(:write).and_raise(ActiveRecord::ConnectionFailed, 'down')

    expect { described_class.expire! }.not_to raise_error
  end

  it 'does not bring old entries back when the version itself is evicted' do
    described_class.fetch('key') { 'old bank' }
    Rails.cache.delete(described_class::VERSION_KEY)

    expect(described_class.fetch('key') { 'new bank' }).to eq('new bank')
  end
end
