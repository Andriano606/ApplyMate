Feature: Editing a very long search filter
  A preset of a couple of hundred tags does not fit into a URL (Puma answers 400 over 10 KB),
  yet it opens, loses a tag by its cross, survives a reload and can be saved.

  Background:
    Given the OAuth user is "Andrii" with email "andrii@example.com"
    And I am logged in as Andrii Kuluev
    And a job source exists
    And the vacancy search index is refreshed
    And the last User has a saved filter "Huge" with 76 wanted and 121 unwanted tags

  Scenario: Removing a tag with its cross and saving the preset
    When I visit the Vacancy index page
    And I click on "Huge"
    Then the search bar has 76 wanted and 121 unwanted tags
    When I remove the search tag "applicants based only in country 1"
    Then the search bar has 76 wanted and 120 unwanted tags
    When I reload the page
    Then the search bar has 76 wanted and 120 unwanted tags
    When I click on "Зберегти в «Huge»"
    Then I do not see link "Зберегти в «Huge»"
    And the search bar has 76 wanted and 120 unwanted tags
    And the saved filter "Huge" has 120 unwanted tags

  Scenario: The preset opened by default on the home page can be edited too
    Given the saved filter "Huge" is the default of its user
    When I visit the home page
    And I remove the search tag "wanted technology 76"
    Then the search bar has 75 wanted and 121 unwanted tags
