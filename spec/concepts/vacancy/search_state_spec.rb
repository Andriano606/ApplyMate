# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::SearchState do
  let(:short) { { include_tags: %w[ruby rails], include_ops: %w[and], exclude_tags: %w[php] } }
  let(:long) do
    { include_tags: (1..150).map { |n| "віддалена робота #{n}" },
      include_ops:  [ 'and' ] * 149,
      exclude_tags: (1..150).map { |n| "located in the united states #{n}" } }
  end

  def unpack(query)
    described_class.unpack!(ActionController::Parameters.new(query))
  end

  it 'keeps a short state as plain readable params, without the empty ones' do
    expect(described_class.query(**short)).to eq(short)
    expect(described_class.query(include_tags: %w[ruby], include_ops: [], exclude_tags: nil)).to eq(include_tags: %w[ruby])
  end

  it 'packs a state too long for a URL and restores it exactly' do
    query = described_class.query(**long, saved_filter_id: 'abc')

    expect(long.to_query.bytesize).to be > 10.kilobytes
    expect(query.keys).to contain_exactly(:packed_search, :saved_filter_id)
    expect(query.to_query.bytesize).to be < 5.kilobytes

    params = unpack(query)
    expect(long.keys.index_with { |key| params[key] }).to eq(long)
    expect(params).not_to have_key(:packed_search)
  end

  it 'leaves params without a packed state alone' do
    expect(unpack(short)[:include_tags]).to eq(%w[ruby rails])
  end

  it 'rejects a broken packed state' do
    packed = described_class.query(**long)[:packed_search]

    [ 'not base64!', 'YWJj', packed.first(packed.size / 2), Base64.urlsafe_encode64(Zlib.deflate('[]')) ].each do |value|
      expect { unpack(packed_search: value) }.to raise_error(ActionController::BadRequest)
    end
  end

  it 'refuses a small param that inflates into a huge state' do
    bomb = Base64.urlsafe_encode64(Zlib.deflate('a' * (described_class::MAX_UNPACKED_BYTES * 3)))

    expect { unpack(packed_search: bomb) }.to raise_error(ActionController::BadRequest)
  end
end
