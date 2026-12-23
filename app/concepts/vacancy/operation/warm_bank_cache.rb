# frozen_string_literal: true

# Fills Vacancy::BankCache with what people see when they open the site: the unfiltered home
# page and the home page of every user with a default preset (a big preset takes Elasticsearch
# about a second), with their preset counters. Runs after each sync, which empties the cache.
# Result model: how many home pages were warmed.
#
# It runs the operations the page itself runs, so the entries have exactly the keys the page asks for.
class Vacancy::Operation::WarmBankCache < ApplyMate::Operation::Base
  MAX_USERS = 50

  def perform!(**)
    skip_authorize

    Vacancy::Operation::CountBySource.call
    self.model = [ nil, *users ].count { |user| warm(user) }
  end

  private

  def users
    User.where.not(default_saved_filter_id: nil).includes(:default_saved_filter)
        .order(updated_at: :desc).limit(MAX_USERS)
  end

  # A preset Elasticsearch refuses (too many clauses) must not leave the other users cold;
  # any other failure stops the run instead of repeating it for everyone.
  def warm(user)
    Home::Operation::Index.call(params: {}, current_user: user)
    SavedFilter::Operation::Counts.call(saved_filters: user.saved_filters.order(:name)) if user
    true
  rescue Elastic::Transport::Transport::Errors::BadRequest => e
    Rails.logger.error("Vacancy::Operation::WarmBankCache: user #{user&.id}: #{e.message.first(500)}")
    false
  end
end
