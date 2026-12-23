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
