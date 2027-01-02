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

VACANCY_SKELETONS = '[data-test-id="vacancy-skeletons"]'.freeze

Then('the vacancy list is loading') do
  expect(page).to have_css('#vacancy-search[aria-busy="true"]')
  # An empty list has no cards to cover
  expect(page).to have_css(VACANCY_SKELETONS, visible: :visible) if page.has_css?('[id^="vacancy_"]', wait: 0)
end

Then('the vacancy list is not loading') do
  expect(page).to have_no_css('#vacancy-search[aria-busy="true"]')
  expect(page).to have_no_css(VACANCY_SKELETONS, visible: :visible)
end

Then('the search tags take one row') do
  height = find('[data-collapsible-tags-target="content"]').native.rect.height
  expect(height).to be_between(20, 45)
end

SCROLL_TO_TOP = '[data-test-id="scroll-to-top"]'.freeze

Then('the back to top button is shown') do
  expect(page).to have_css("#{SCROLL_TO_TOP}[aria-label='#{I18n.t('vacancy.scroll_to_top')}']", visible: :visible)
end

Then('the back to top button is hidden') do
  expect(page).to have_css(SCROLL_TO_TOP, visible: :hidden)
  expect(page).to have_no_css(SCROLL_TO_TOP, visible: :visible)
end

Then('the page scrolls smoothly to the top') do
  expect(evaluate_script('window.scrollAfterClick')).to be_positive
  wait_for { evaluate_script('window.scrollY') }.to eq(0)
end

Then('the page is at the top at once') do
  expect(evaluate_script('window.scrollAfterClick')).to eq(0)
end

Then('the back to top button covers no card or page link') do
  covered = evaluate_script(<<~JS)
    (() => {
      const button = document.querySelector('#{SCROLL_TO_TOP}').getBoundingClientRect();
      return [...document.querySelectorAll('[id^="vacancy_"], #vacancy-search nav a')].filter((element) => {
        const box = element.getBoundingClientRect();
        return box.left < button.right && box.right > button.left && box.top < button.bottom && box.bottom > button.top;
      }).length;
    })()
  JS
  expect(covered).to eq(0)
end

Then('the vacancy list shows page {int}') do |number|
  expect(page).to have_css('#vacancy-search [aria-current="page"]', text: number.to_s)
end
