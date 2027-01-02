Feature: Site footer
  Every page ends with a quiet line: the name, the year and a link to the
  feedback page. It follows the content and never covers it.

  Scenario: A short page ends with the footer at the bottom of the window
    Given the window is 1024 by 900
    When I visit the Feedback index page
    Then the footer is at the bottom of the window
    And the page does not scroll

  Scenario: On a phone the footer fits and follows the content
    Given the window is 390 by 500
    When I visit the Feedback index page
    Then the footer follows the content
    And the page does not scroll sideways

  Scenario: The footer leads to the feedback page
    When I visit the home page
    And I click on "Відгуки" in the footer
    Then the address is "/feedbacks"
