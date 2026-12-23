# frozen_string_literal: true

class Vacancy::Component::Index < ApplyMate::Component::Base
  def initialize(vacancies:, include_tags: nil, include_ops: nil, exclude_tags: nil, saved_filter: nil, **)
    @saved_filter = saved_filter
    @vacancies = vacancies
    @include_tags = include_tags
    @include_ops = include_ops
    @exclude_tags = exclude_tags
  end

  private

  def search_params
    Vacancy::SearchState.query(include_tags: @include_tags, include_ops: @include_ops, exclude_tags: @exclude_tags,
                               saved_filter_id: @saved_filter&.hashid)
  end
end
