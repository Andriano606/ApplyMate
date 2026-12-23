# frozen_string_literal: true

class Vacancy::Job::WarmBankCache < ApplicationJob
  queue_as :default

  def perform
    # The run has expired the cache already, but a write Solid Cache could not make then would
    # leave the old results for a day, and this job would only read them.
    Vacancy::BankCache.expire!
    Vacancy::Operation::WarmBankCache.call
  end
end
