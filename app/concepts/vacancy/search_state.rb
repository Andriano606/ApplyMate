# frozen_string_literal: true

# The search bar's state (tags and ops) as URL params. A filter may hold hundreds of tags, and
# Puma answers 400 to a query string over 10 KB, so a long state travels deflated in one param;
# a short one stays readable. Every link that carries the state is built with .query, and every
# operation such a link leads to calls .unpack! first.
class Vacancy::SearchState
  KEYS               = %i[include_tags include_ops exclude_tags].freeze
  PACKED_PARAM       = :packed_search
  MAX_PLAIN_BYTES    = 2_000     # the state is repeated in every pager link, so well under Puma's limit
  MAX_UNPACKED_BYTES = 1.megabyte # a tiny param can inflate a thousandfold

  class << self
    def query(include_tags:, include_ops:, exclude_tags:, saved_filter_id: nil)
      state = { include_tags:, include_ops:, exclude_tags: }.compact_blank
      state = { PACKED_PARAM => pack(state) } if state.to_query.bytesize > MAX_PLAIN_BYTES

      { **state, saved_filter_id: }.compact_blank
    end

    def unpack!(params)
      packed = params.delete(PACKED_PARAM)
      return params if packed.blank?

      state = JSON.parse(inflate(Base64.urlsafe_decode64(packed.to_s)))
      raise ArgumentError, 'state is not a hash' unless state.is_a?(Hash)

      KEYS.each { |key| params[key] = Array(state[key.to_s]).map(&:to_s) }
      params
    rescue ArgumentError, Zlib::Error, JSON::ParserError
      raise ActionController::BadRequest, "Invalid #{PACKED_PARAM}"
    end

    private

    def pack(state)
      Base64.urlsafe_encode64(Zlib.deflate(state.to_json, Zlib::BEST_COMPRESSION), padding: false)
    end

    def inflate(data)
      json     = String.new # binary: a chunk may end inside a character
      inflater = Zlib::Inflate.new
      inflater.inflate(data) do |chunk|
        json << chunk
        raise ArgumentError, 'state is too big' if json.bytesize > MAX_UNPACKED_BYTES
      end
      inflater.finish
      json.force_encoding(Encoding::UTF_8)
    ensure
      inflater&.close
    end
  end
end
