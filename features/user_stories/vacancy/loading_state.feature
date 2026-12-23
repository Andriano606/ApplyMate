Feature: Loading state of the vacancy list
  While a changed filter or another page is being fetched, skeleton cards cover the ones on
  screen under a label with a spinner, and the search bar stays usable.

  Background:
    Given the OAuth user is "Andrii" with email "andrii@example.com"
    And I am logged in as Andrii Kuluev
    And a job source exists
    And 16 vacancies exist
    And the vacancy search index is refreshed
    And the last User has a saved filter "Huge" with 2 wanted and 2 unwanted tags

  Scenario: Changing the filter
    When I visit the Vacancy index page
    Then the vacancy list is not loading
    Given the vacancy search is held back
    When I click on "Huge"
    Then the vacancy list is loading
    When the vacancy search is let through
    Then the vacancy list is not loading
    And the search bar has 2 wanted and 2 unwanted tags
    Given the vacancy search is held back
    When I remove the search tag "wanted technology 1"
    Then the vacancy list is loading
    When the vacancy search is let through
    Then the vacancy list is not loading
    And the search bar has 1 wanted and 2 unwanted tags

  Scenario: Opening the next page
    When I visit the Vacancy index page
    And the vacancy search is held back
    And I click on "2"
    Then the vacancy list is loading
    When the vacancy search is let through
    Then the vacancy list is not loading

  Scenario: Coming back to a page that was left while it was loading
    Given the saved filter "Huge" is the default of its user
    And the last User has a saved filter "Small" with 1 wanted and 0 unwanted tags
    When I visit the home page
    And the next vacancy search is held back
    And I remove the search tag "wanted technology 1"
    Then the vacancy list is loading
    When I click on "Small"
    Then the search bar has 1 wanted and 0 unwanted tags
    And the vacancy list is not loading
    And the address is "/vacancies"
    # Opening a preset makes it the default. Turbo usually restores the home page from its snapshot,
    # but may ask the server again, which must then answer with the same preset.
    Given the saved filter "Huge" is the default of its user
    When I go back
    Then the search bar has 2 wanted and 2 unwanted tags
    And the vacancy list is not loading
