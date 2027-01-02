# Elasticsearch only makes freshly indexed documents searchable after a refresh,
# and the default interval (1s) is too slow to rely on inside a scenario.
Given('the vacancy search index is refreshed') do
  Vacancy.__elasticsearch__.refresh_index!
end

Given('{int} vacancies exist') do |count|
  create_list(:vacancy, count, source: Source.last)
end

# Only the pager: the cards are those of the page that was asked for
Given('the vacancy list is on page {int} of {int}') do |number, total|
  pages = WillPaginate::Collection.new(number, WillPaginate.per_page, total * WillPaginate.per_page)
  allow_any_instance_of(Vacancy::Component::List).to receive(:pager_pages).and_return(pages)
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

# Emulated, unlike a resized window: headless Chrome keeps windows wider than a phone.
Given('the screen is {int} by {int}') do |width, height|
  page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride',
                                  width:, height:, deviceScaleFactor: 1, mobile: false)
  @emulated_screen = true
end

Given('I prefer reduced motion') do
  page.driver.browser.execute_cdp('Emulation.setEmulatedMedia',
                                  features: [ { name: 'prefers-reduced-motion', value: 'reduce' } ])
  @emulated_media = true
end

# The browser is shared by all scenarios
After do
  page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride') if @emulated_screen
  page.driver.browser.execute_cdp('Emulation.setEmulatedMedia', features: []) if @emulated_media
end
