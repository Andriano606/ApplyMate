VACANCY_DESCRIPTION = '[data-test-id="vacancy-description"]'.freeze

Then('the vacancy description renders {int} bullet points') do |count|
  expect(page).to have_css("#{VACANCY_DESCRIPTION} ul li", count: count)
end

Then('the vacancy description renders {string} in bold') do |text|
  expect(page).to have_css("#{VACANCY_DESCRIPTION} strong", text: text)
end

Then('the vacancy description contains no {string} element') do |tag|
  expect(page).to have_no_css("#{VACANCY_DESCRIPTION} #{tag}", visible: :all)
end

# Counts the hidden fields the search bar submits, so pills collapsed out of sight count too.
Then('the search bar has {int} wanted and {int} unwanted tags') do |wanted, unwanted|
  expect(page).to have_css('input[name="include_tags[]"]', visible: :all, count: wanted)
  expect(page).to have_css('input[name="exclude_tags[]"]', visible: :all, count: unwanted)
end

VACANCY_SPINNER = '[data-test-id="vacancy-results-spinner"]'.freeze
VACANCY_SKELETONS = '[data-test-id="vacancy-skeletons"]'.freeze

Then('the vacancy list is loading') do
  expect(page).to have_css('#vacancy-search[aria-busy="true"]')
  expect(page).to have_css(VACANCY_SPINNER, visible: :visible)
  # An empty list has no cards to cover
  expect(page).to have_css(VACANCY_SKELETONS, visible: :visible) if page.has_css?('[id^="vacancy_"]', wait: 0)
end

Then('the vacancy list is not loading') do
  expect(page).to have_no_css('#vacancy-search[aria-busy="true"]')
  expect(page).to have_no_css(VACANCY_SPINNER, visible: :visible)
  expect(page).to have_no_css(VACANCY_SKELETONS, visible: :visible)
end

Then('the search tags take one row') do
  height = find('[data-collapsible-tags-target="content"]').native.rect.height
  expect(height).to be_between(20, 45)
end
