Given('the last User has a saved filter {string} with {int} wanted and {int} unwanted tags') do |name, wanted, unwanted|
  User.last.saved_filters.create!(
    name:,
    include_tags: (1..wanted).map { |n| "wanted technology #{n}" },
    include_ops:  [ 'or' ] * [ wanted - 1, 0 ].max,
    exclude_tags: (1..unwanted).map { |n| "applicants based only in country #{n}" }
  )
end

Given('the saved filter {string} is the default of its user') do |name|
  saved_filter = SavedFilter.find_by!(name:)
  saved_filter.user.update!(default_saved_filter: saved_filter)
end
