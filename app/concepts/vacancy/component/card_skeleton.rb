# frozen_string_literal: true

# What a Vacancy::Component::Card looks like while its content is on the way: the same box with
# grey bars where the logo, the title and the text will be. Keep its layout in step with the card.
# The highlight runs across it only while the search frame is loading.
class Vacancy::Component::CardSkeleton < ApplyMate::Component::Base
  BAR = 'block rounded-full bg-gray-200/80 dark:bg-gray-700'
  TEXT_LINES = %w[w-full w-11/12 w-full w-10/12 w-7/12].freeze
  FOOTER_LINKS = %w[w-16 w-36].freeze
end
