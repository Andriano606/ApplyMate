# frozen_string_literal: true

# Cache of everything computed from the vacancy bank as a whole: search result pages, preset
# counters, totals per source. The bank changes only when a sync run writes to it (or an admin
# deletes a source), so an entry lives until the next .expire! — a version kept in the cache itself is part of every key, and
# replacing it orphans all entries at once (Solid Cache evicts them by age).
#
# TTL only bounds the staleness left by a run that was killed before it could expire the cache.
class Vacancy::BankCache
  VERSION_KEY = 'vacancy_bank/version'
  TTL         = 1.day

  class << self
    # The version is read before the block runs, so a result computed from the old bank can
    # never be stored under the version that replaced it.
    def fetch(*key, &)
      Rails.cache.fetch([ 'vacancy_bank', version, *key ], expires_in: TTL, &)
    end

    # Call after writing vacancies. The index is refreshed first: Elasticsearch shows new
    # documents up to a second later, and a search in that second would cache the old results
    # under the new version. Failures are only logged: the write this follows is already done.
    def expire!
      logging_failure('index refresh') { Vacancy.__elasticsearch__.refresh_index! }
      logging_failure('new version') { Rails.cache.write(VERSION_KEY, SecureRandom.hex(8)) }
    end

    private

    # An evicted version is replaced by a new one, never by a fixed default, which would bring
    # entries of an older bank back.
    def version
      Rails.cache.fetch(VERSION_KEY) { SecureRandom.hex(8) }
    end

    def logging_failure(step)
      yield
    rescue StandardError => e
      Rails.logger.error("Vacancy::BankCache: #{step} failed: #{e.class}: #{e.message}")
    end
  end
end
