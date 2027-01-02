# frozen_string_literal: true

# The name of the job board a vacancy came from, in the board's own colour wherever the vacancy is shown.
class Vacancy::Component::SourceBadge < ApplyMate::Component::Base
  # Keyed by scraper: a source's name is free text an admin can edit.
  COLORS = {
    'ApplyMate::Scraper::Djinni'         => :green,
    'ApplyMate::Scraper::Dou'            => :sky,
    'ApplyMate::Scraper::RobotaUa'       => :rose,
    'ApplyMate::Scraper::Wellfound'      => :violet,
    'ApplyMate::Scraper::WeWorkRemotely' => :amber
  }.freeze

  def initialize(source:)
    @source = source
  end

  def call
    badge(label: @source.name, color: COLORS.fetch(@source.scraper, :gray))
  end
end
