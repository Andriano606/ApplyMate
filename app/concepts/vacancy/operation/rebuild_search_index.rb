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

  TEMP_SUFFIX     = '_rebuild'
  REINDEX_TIMEOUT = '30m'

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
  end

  private

  def recreate(name)
    @es.delete_index!(index: name) if @es.client.indices.exists?(index: name)
    @es.create_index!(index: name)
  end

  def copy(from, to, expected)
    @es.client.reindex(body: { source: { index: from }, dest: { index: to } },
                       wait_for_completion: true, refresh: true, timeout: REINDEX_TIMEOUT)
    copied = @es.client.count(index: to)['count']
    raise CountMismatchError, "#{from} → #{to}: #{copied} of #{expected} documents" unless copied == expected
  end
end
