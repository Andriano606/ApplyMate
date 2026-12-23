# frozen_string_literal: true

# Live vacancy count per source (result model: { source_id => count }). One
# grouped scan instead of a COUNT per source, kept in Vacancy::BankCache because
# the numbers only move when a sync run inserts or deletes vacancies. Shared by
# the totals widget and the MCP `list_sources` tool.
class Vacancy::Operation::CountBySource < ApplyMate::Operation::Base
  def perform!(**)
    skip_authorize

    self.model = Vacancy::BankCache.fetch('counts_by_source') { Vacancy.group(:source_id).count }
  end
end
