When('I click on {string} in the footer') do |text|
  within('footer') { click_link(text) }
end
