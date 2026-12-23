# Elasticsearch only makes freshly indexed documents searchable after a refresh,
# and the default interval (1s) is too slow to rely on inside a scenario.
Given('the vacancy search index is refreshed') do
  Vacancy.__elasticsearch__.refresh_index!
end

Given('{int} vacancies exist') do |count|
  create_list(:vacancy, count, source: Source.last)
end

# Every search ("the next": only the first one) waits in the server until "the vacancy search is
# let through", so a scenario can look at the page while its request is running.
Given(/^the (next )?vacancy search is held back$/) do |only_next|
  @search_gate = gate = Queue.new
  open_for_rest = Concurrent::AtomicBoolean.new(false)
  allow(Vacancy).to receive(:search).and_wrap_original do |search, *args|
    gate.pop unless only_next && !open_for_rest.make_true
    search.call(*args)
  end
end

After { @search_gate&.close }
