# frozen_string_literal: true

class VacanciesController < ApplicationController
  def index
    endpoint Vacancy::Operation::Index, Vacancy::Component::Index
    response.headers['Content-Location'] = search_state_path if request.post?
  end

  def show
    endpoint Vacancy::Operation::Show, Vacancy::Component::Show
  end

  private

  # The GET address of what a posted search rendered (turbo-form puts it into the address bar);
  # the operation has already applied the added / removed tags to params.
  def search_state_path
    vacancies_path(Vacancy::SearchState.query(include_tags: params[:include_tags],
                                              include_ops:  params[:include_ops],
                                              exclude_tags: params[:exclude_tags],
                                              saved_filter_id: params[:saved_filter_id]))
  end
end
