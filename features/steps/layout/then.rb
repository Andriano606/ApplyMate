Then('the footer is at the bottom of the window') do
  bottom = find('footer').evaluate_script('this.getBoundingClientRect().bottom')
  expect(bottom).to be_within(1).of(page.evaluate_script('window.innerHeight'))
end

Then('the footer follows the content') do
  top = find('footer').evaluate_script('this.getBoundingClientRect().top')
  expect(top).to be >= find_by_id('main-content').evaluate_script('this.getBoundingClientRect().bottom')
end

Then('the page does not scroll') do
  expect(page.evaluate_script('document.documentElement.scrollHeight <= window.innerHeight')).to be(true)
end

Then('the page does not scroll sideways') do
  expect(page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')).to be(true)
end
