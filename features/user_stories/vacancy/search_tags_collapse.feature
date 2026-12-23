Feature: Collapsing a long search filter
  A filter with many tags is cut to a couple of rows; a toggle under the bar expands it.

  Background:
    Given the OAuth user is "Andrii" with email "andrii@example.com"
    And I am logged in as Andrii Kuluev
    And a job source exists
    And the vacancy search index is refreshed
    And the last User has the following SavedFilter records:
      | name  | include_tags | include_ops | exclude_tags |
      | Short | ["ruby"]     | []          | []           |
      | Long  | ["technology1","technology2","technology3","technology4","technology5","technology6","technology7","technology8","technology9","technology10","technology11","technology12","technology13","technology14","technology15","technology16","technology17","technology18","technology19","technology20","technology21","technology22","technology23","technology24","technology25","technology26","technology27","technology28","technology29","technology30","technology31","technology32","technology33","technology34","technology35","technology36","technology37","technology38","technology39","technology40"] | [] | [] |

  Scenario: A long filter starts collapsed and expands on demand
    When I visit the Vacancy index page
    And I click on "Long"
    Then I see button "Показати всі (40)"
    When I click on "Показати всі (40)"
    Then I see button "Згорнути"
    When I click on "Згорнути"
    Then I see button "Показати всі (40)"

  # The page is painted before application.js has loaded; a bar that is cut only then jumps.
  Scenario: A long filter is already collapsed when the page is first painted
    Given the saved filter "Long" is the default of its user
    And the main script never loads
    When I visit the home page
    Then I see button "Показати всі (40)"
    And the search tags take one row

  Scenario: A short filter has no toggle
    When I visit the Vacancy index page
    And I click on "Short"
    Then I do not see button "Показати всі (1)"
