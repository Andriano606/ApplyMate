Feature: Back to top of the vacancy list
  A round button in the corner takes the reader of a long list back to the search.

  Background:
    Given a job source exists
    And 31 vacancies exist
    And the vacancy search index is refreshed

  Scenario: On a phone the button shows up after two screens
    Given the screen is 390 by 780
    When I visit the Vacancy index page
    Then the back to top button is hidden
    When I scroll down 1500 pixels
    Then the back to top button is hidden
    When I scroll down 1600 pixels
    Then the back to top button is shown
    When I press the back to top button
    Then the page scrolls smoothly to the top
    And the back to top button is hidden

  Scenario: On a computer the button shows up from the middle of the page
    Given the screen is 1280 by 800
    When I visit the home page
    Then the back to top button is hidden
    When I scroll to the bottom
    Then the back to top button is shown
    And the back to top button covers no card or page link

  # The pager is widest in the middle of a long list
  Scenario Outline: The button leaves the page links free on a <width> pixel screen
    Given the screen is <width> by <height>
    And the vacancy list is on page 1667 of 3333
    When I visit the Vacancy index page
    And I scroll to the bottom
    Then the back to top button is shown
    And the back to top button covers no card or page link

    Examples:
      | width | height |
      | 320   | 568    |
      | 360   | 740    |
      | 768   | 1024   |
      | 1024  | 768    |
      | 1152  | 800    |
      | 1280  | 800    |

  Scenario: The button keeps working after the list is replaced
    Given the screen is 1280 by 800
    And the OAuth user is "Andrii" with email "andrii@example.com"
    And I am logged in as Andrii Kuluev
    And the last User has a saved filter "Unwanted" with 0 wanted and 2 unwanted tags
    And the last User has a saved filter "Nothing" with 2 wanted and 0 unwanted tags
    When I visit the Vacancy index page
    And I click on "2"
    Then the vacancy list shows page 2
    When I scroll to the bottom
    Then the back to top button is shown
    When I click on "Unwanted"
    Then the search bar has 0 wanted and 2 unwanted tags
    When I scroll to the bottom
    And I remove the search tag "applicants based only in country 1"
    Then the search bar has 0 wanted and 1 unwanted tags
    And the back to top button is shown
    When I click on "Nothing"
    Then the search bar has 2 wanted and 0 unwanted tags
    And the back to top button is hidden

  Scenario: No animation for people who asked for less motion
    Given the screen is 390 by 780
    And I prefer reduced motion
    When I visit the Vacancy index page
    And I scroll down 2000 pixels
    And I press the back to top button
    Then the page is at the top at once
