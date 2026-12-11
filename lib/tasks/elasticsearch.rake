# frozen_string_literal: true

namespace :elasticsearch do
  desc 'Rebuild the vacancies index with the current mapping (Vacancy::Operation::RebuildSearchIndex)'
  task rebuild_vacancies: :environment do
    documents = Vacancy::Operation::RebuildSearchIndex.call.model
    puts "Vacancies index rebuilt: #{documents} documents" # rubocop:disable Rails/Output
  end
end
