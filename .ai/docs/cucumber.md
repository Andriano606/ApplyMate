# Cucumber / Feature Tests

Feature files live in `features/user_stories/`. Steps are in `features/steps/`, split the
same way as `app/concepts/`:

- `generic/{given,when,then}.rb` — steps that work for any model or page (`I click on`,
  `the following {word} records:`).
- `<resource>/{given,when,then}.rb` — steps that belong to one domain: `source/given.rb`,
  `vacancy/given.rb`, `saved_filter/then.rb`.

A step that names a model belongs in that resource's folder, not in `generic/`. Everything
under `features/` is auto-required, so a new folder or file needs no wiring.

## Given Steps

### Seed records from a table

```gherkin
Given the following Vacancy records:
  | title           | company_name |
  | Rails Developer | Acme Corp    |
```

Values are auto-coerced: integers (`42`), floats (`3.14`), booleans (`true`/`false`), JSON arrays/objects. Uses `find_or_create_by!`.

### Update an existing record

```gherkin
# Update the last record of that model
Given the last SavedFilter record has:
  | name | Backend |

# Update by attribute value
Given the Vacancy with title "Rails Developer" has:
  | company_name | New Corp |
```

### Create child records on the last parent

```gherkin
Given the last User has the following SavedFilter records:
  | name    |
  | Backend |
```

### OAuth / session setup

```gherkin
Given the OAuth user is "Test User" with email "test@example.com"
Given I am logged in as Andrii Kuluev
```

### Records the table step cannot build

`Given the following {word} records:` uses `find_or_create_by!`, so it cannot satisfy
models that validate an attachment. FactoryBot is available in steps
(`features/support/factory_bot.rb`), and `Source` has its own step because of the
required logo:

```gherkin
Given a job source exists
Given the last Source has the following Vacancy records:
  | external_id | title          | company_name | description |
  | ruby-1      | Ruby Developer | Acme         | Backend role |
```

### Make indexed vacancies searchable

Elasticsearch callbacks fire in Cucumber, but a document is only searchable after a
refresh, and the default interval (1s) is too slow to rely on mid-scenario:

```gherkin
Given the vacancy search index is refreshed
Given 16 vacancies exist                  # of the last Source; refresh the index after it
Given the vacancy search is held back     # every search waits in the server until the next step;
                                          # "the next vacancy search …" holds only one
When the vacancy search is let through
Then the vacancy list is loading          # frame aria-busy + skeleton cards; also "is not loading"
Then the address is "/vacancies"          # path only; wait for it before going back
Given the main script never loads         # the page as first painted, before application.js
When I go back                            # the browser's Back; Turbo restores its snapshot
Given the vacancy list is on page 1667 of 3333   # the pager only, without creating the vacancies
Given the screen is 390 by 780            # emulated viewport, reset after the scenario
Given I prefer reduced motion             # emulated media feature, reset after the scenario
When I scroll down 1600 pixels            # to that offset from the top, without animation
When I scroll to the bottom
When I press the back to top button       # a real click: fails if something covers the button
Then the back to top button is shown      # also "is hidden"
Then the vacancy list shows page 2
```

### Feedback and MCP modal

```gherkin
Given "Olena" has left a 9/10 feedback "Saves me hours"        # review by another user (factory)
When I filter the feedback by positive                          # positive | neutral | negative | all
Then I see 3 feedback cards                                     # other people's reviews; the viewer's own pinned review is not counted
When I pick the rating 8                                        # clicks the visible chip <label> of the radio picker (inputs are sr-only)
Given an admin "Support" has replied "Text" under the review by "Olena"
When I start a reply under the review by "Olena"                # clicks the <summary> of the collapsed reply <details>
When I fill in the reply with "Text"                            # textarea of the open reply form
When I send the reply                                           # submits the OPEN form (an admin sees one form per review)
Then the thread under the review by "Olena" shows "Text"        # scoped to that review's [data-test-id="feedback-thread"]
Then there is no reply form on the page
When I delete my feedback and confirm                           # trash button on the own card + native confirm
Then I see the call to write a feedback                         # own panel back to the CTA
Then the feedback "Remove me" no longer exists
Then the navbar unread badge shows "1"                          # count inside [data-test-id="navbar-unread-badge"]
Then the unread replies filter is shown                         # pill [data-test-id="feedback-filter-unread"]
When I sign in as "Petro" with email "petro@example.com"        # own uid per email, so several users can alternate in one scenario
When I sign out                                                 # navbar sign-out + waits for the flash
Then the navbar shows the unread feedback reply badge           # [data-test-id="navbar-unread-badge"] (desktop)
Then the navbar shows no unread feedback reply badge
Then the reply "Text" is marked as new                          # [data-test-id="feedback-reply-new"] inside that reply
Then the reply "Text" is not marked as new
Then my own feedback shows "Handy vacancy bank"                 # [data-test-id="own-feedback"]
When I press the Connect Claude button in the navbar                     # JS click on the navbar button (opens the modal)
When I remember the MCP token                                   # stores the current personal token of the last User
When I regenerate the MCP token and confirm                     # accepts the data-turbo-confirm dialog
Then the MCP command has a placeholder instead of a token
Then the MCP token status says no token was created             # [data-test-id="mcp-token-status"]
Then the MCP command contains the personal token of the last User   # [data-test-id="mcp-command"], waits for the async create
Then the MCP token status says a token exists
Then the MCP command no longer contains the earlier token
Then no personal MCP token exists
Then the last User has 1 personal MCP token
```

The copy button writes to the clipboard, which headless Chrome denies unless the
origin is granted `clipboardReadWrite` (CDP `Browser.grantPermissions`); the driver in
`features/support/env.rb` does not grant it. Assert on the rendered DOM, not the clipboard.
Do not name a step "I open the ..." - it collides with the generic page-visit regex.

## When Steps

### Navigate to a page

```gherkin
When I visit the home page
When I open the admin dashboard
When I visit the Vacancy index page
When I visit the show Vacancy page                  # uses @vacancy or Vacancy.last
When I visit the Vacancy index page with source_id 5   # "with <param> <value>" adds a query param
```

The step infers the route using `polymorphic_path`. Namespace prefix `admin` routes to `admin_*_path`.

### Form interactions

```gherkin
When I fill in "Name" with "Acme"           # plain fill_in
When I fill in "Search" with "rails"        # if field has data-action="turbo-form#update",
                                            # types char-by-char and waits for Turbo response
When I check "Active"
When I choose "Option A"
When I select "Value" from "Dropdown"
When I set field "vacancy[title]" to "Rails"   # by name attribute
When I attach the file "photo.jpg" to "Logo"    # from spec/fixtures/files/
```

### Buttons and links

```gherkin
When I click on "Submit"         # works for both links and buttons, uses JS click
When I click the edit button for "Acme Corp" in the table
When I click the delete button for "Acme Corp" in the table   # confirms dialog
```

`I click on` fires a JS click, which does **not** move the pointer.

### Hover-only UI

Headless Chrome has no pointing device and reports `(hover: none)`, while Tailwind v4
wraps every `hover:` / `group-hover:` rule in `@media (hover: hover)`. The driver in
`features/support/env.rb` therefore declares a mouse via `--blink-settings`, so
hover-only elements behave like on a desktop (Selenium treats `opacity: 0` as not visible,
so `I do not see button` holds until the element is hovered).

## Then Steps

### Text and flash messages

```gherkin
Then I see text "Welcome"
Then I do not see text "Error"
Then I see notice "Record saved"       # checks [data-flash-target="message"]
Then I see alert "Invalid input"
```

### Vacancy page

```gherkin
When I click on "Description" in the vacancy page navigation   # scoped to the vacancy page nav (I18n vacancy.show.nav.title)
Then the vacancy description renders 3 bullet points
Then the vacancy description renders "Requirements" in bold
Then the vacancy description contains no "script" element
```

### Saved filter pills

```gherkin
Given the last User has a saved filter "Huge" with 76 wanted and 121 unwanted tags
Given the saved filter "Huge" is the default of its user
When I remove the search tag "php"        # the cross of that pill in the search bar
Then the search bar has 76 wanted and 120 unwanted tags   # counts the hidden fields, collapsed pills included
Then the saved filter "Huge" has 120 unwanted tags
Then the preset "Backend" shows "2"       # scoped to that pill only (name + current count)
```

### Modal

```gherkin
Then I should see the modal
Then I should not see the modal
```

Checks for `[data-controller="turbo-modal"]`.

### Form validation errors

```gherkin
Then I see error "can't be blank" under "vacancy[title]"
```

### Database assertions (async-safe)

```gherkin
Then the last SavedFilter record should have:
  | name | Backend |

Then the SavedFilter with name "Backend" record should have:
  | name | Backend |

Then the following Vacancy records should exist:
  | title           | company_name |
  | Rails Developer | Acme Corp    |
```

These use `rspec/wait` (`wait_for`) so they poll until the DB matches (useful after background jobs).

### Table assertions

```gherkin
Then I should see the table:
  | Name            | Company  |
  | Rails Developer | Acme Corp |
```

Asserts both header names (in order) and row content (in order).

### Form values

```gherkin
Then I should see the form with values:
  | vacancy[title] | Rails Developer |
```

## Support: Background Jobs

Defined in `features/support/jobs.rb`. Jobs run **immediately** (synchronous) in Cucumber tests:

```ruby
ActiveJob::Base.queue_adapter.immediate = true
```

No need to manually drain queues in steps.

## Support: Elasticsearch

Defined in `features/support/elasticsearch.rb`. The index is recreated once per suite (`BeforeAll`/`AfterAll`). Before each scenario, all documents are wiped via `delete_by_query` with `refresh: true`.

Documents indexed via `after_commit` callbacks **do** fire in Cucumber (no transaction wrapping by default), so Elasticsearch callbacks work automatically in feature tests.

## Waiting for Async

`rspec/wait` is included globally via `features/support/wait_for.rb`. Use it in custom steps:

```ruby
wait_for { SavedFilter.last&.name }.to eq("Backend")
```

`Capybara.default_max_wait_time` is set to **30 seconds** in `features/support/jobs.rb`.
