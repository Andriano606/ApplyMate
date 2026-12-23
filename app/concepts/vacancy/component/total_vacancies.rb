# frozen_string_literal: true

class Vacancy::Component::TotalVacancies < ApplyMate::Component::Base
  private

  def total_vacancies
    @total_vacancies ||= begin
      counts = Vacancy::Operation::CountBySource.call.model
      Source.all.map { |source| ApplyMate::Operation::Struct.new(source:, count: counts[source.id].to_i) }
    end
  end

  # The width follows from the picture's proportions: without them the row moves when it loads.
  def logo_dimensions(source)
    source.logo.blob.metadata.symbolize_keys.slice(:width, :height)
  end

  def total_count
    total_vacancies.sum(&:count)
  end
end
