When('I click on {string} in the vacancy page navigation') do |text|
  within("nav[aria-label='#{I18n.t('vacancy.show.nav.title')}']") { click_link(text) }
end

# The cross is an sr-only checkbox inside the pill, clicked by JS like "I click on".
When('I remove the search tag {string}') do |tag|
  field = find(%(input[name="include_tags[]"][value="#{tag}"], input[name="exclude_tags[]"][value="#{tag}"]), visible: :all)
  index = all(%(input[name="#{field[:name]}"]), visible: :all).map(&:value).index(tag)
  find(%(input[type="checkbox"][name$="#{field[:name].delete_suffix('_tags[]')}_delete_tag[#{index}]"]), visible: :all)
    .execute_script('this.click()')
end

When('the vacancy search is let through') do
  @search_gate.close
end
