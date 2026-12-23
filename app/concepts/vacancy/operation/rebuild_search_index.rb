# frozen_string_literal: true

# Rebuilds the vacancies Elasticsearch index under its own name with the current mapping, for
# mapping changes Elasticsearch cannot apply in place (removing a field, changing a type; the
# boot initializer applies the additive ones). Run as `bin/rails elasticsearch:rebuild_vacancies`.
#
# The documents are copied server-side (_reindex of their stored _source, no database reads)
# through a temporary index: index → TEMP_SUFFIX copy (search still served) → index recreated
# → copy back. Search is incomplete only during the copy back. Each copy must keep the
# document count or the run stops before deleting anything else — so the temporary index is
# left behind holding every document when the copy back fails. Run it when no sync is writing.
class Vacancy::Operation::RebuildSearchIndex < ApplyMate::Operation::Base
  include ApplyMate::Logging

  TEMP_SUFFIX   = '_rebuild'
  # A copy runs as a background Elasticsearch task (a blocking _reindex outlives the client's
  # 60s read timeout) polled every POLL_INTERVAL seconds; one still running after COPY_DEADLINE
  # stops the run (≈1 min per 100k vacancies on staging).
  POLL_INTERVAL = 5
  COPY_DEADLINE = 30.minutes

  CopyFailedError    = Class.new(StandardError)
  CountMismatchError = Class.new(StandardError)

  def perform!(**)
    skip_authorize

    @es    = Vacancy.__elasticsearch__
    index  = @es.index_name
    temp   = "#{index}#{TEMP_SUFFIX}"
    count  = @es.client.count(index:)['count']

    recreate(temp)
    copy(index, temp, count)
    recreate(index)
    copy(temp, index, count)
    @es.delete_index!(index: temp)

    log(event: 'vacancy_search_index_rebuilt', index:, documents: count)
    self.model = count
  ensure
    # Searches made during the copy back found only a part — also when a later step failed.
    Vacancy::BankCache.expire!
  end

  private

  def recreate(name)
    @es.delete_index!(index: name) if @es.client.indices.exists?(index: name)
    @es.create_index!(index: name)
  end

  def copy(from, to, expected)
    task   = @es.client.reindex(body: { source: { index: from }, dest: { index: to } },
                                wait_for_completion: false)['task']
    status = finished(task)
    errors = status['error'] || status.dig('response', 'failures').presence
    raise CopyFailedError, "#{from} → #{to}: #{errors.to_json.first(500)}" if errors

    @es.refresh_index!(index: to)
    copied = @es.client.count(index: to)['count']
    raise CountMismatchError, "#{from} → #{to}: #{copied} of #{expected} documents" unless copied == expected
  end

  def finished(task)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + COPY_DEADLINE

    loop do
      status = @es.client.tasks.get(task_id: task)
      return status if status['completed']
      raise CopyFailedError, "#{task} still running after #{COPY_DEADLINE.inspect}" if
        Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep POLL_INTERVAL
    end
  end
end
