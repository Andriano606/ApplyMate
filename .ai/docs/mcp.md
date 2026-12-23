# MCP server

ApplyMate exposes its vacancy bank to Claude (and any other MCP client) as a
[Model Context Protocol](https://modelcontextprotocol.io) server at `/mcp`, built on the
official `mcp` gem. Read this before adding or changing an MCP tool.

## Transport and auth

- **Streamable HTTP, stateless, JSON responses.** `POST /mcp` carries one JSON-RPC exchange and gets
  one JSON answer; there are no sessions and no SSE streams (`GET /mcp` answers 405). That is why
  `Mcp::Operation::Handle` builds a fresh `MCP::Server` + `StreamableHTTPTransport` per request —
  nothing is shared between Puma threads.
- **API token.** `Authorization: Bearer <token>` — the user's own token from the
  *Connect Claude (MCP)* modal (see below) or one an admin issued in *Admin → API tokens*
  (`ApiToken`, looked up by `UserHandling#user_from_token`, which also stamps `last_used_at`).
  No token / unknown token → `401` with `WWW-Authenticate: Bearer` (`McpPolicy#access?`).
  Every tool runs as the token's user, so saved filters and feedback are that user's.
- DNS-rebinding protection of the gem is off: it protects cookie-authenticated local servers,
  this endpoint only accepts a bearer token, and `Host` is checked by Rails `config.hosts`.

## Layout

| Piece | Role |
|-------|------|
| `McpController#handle` | Calls `Mcp::Operation::Handle`, copies the Rack triple into the response |
| `Mcp::Operation::Handle` | `authorize! :mcp, :access?`, builds server (tools, instructions, `server_context: { current_user: }`); logs every JSON-RPC message as an `mcp_request` event (user, tool, outcome) for the Grafana dashboard «Використання MCP» — `.ai/docs/observability.md` |
| `Mcp::Tool::Base` | `run(operation, server_context, params) { |model| payload }` — runs ONE operation as the token user, verifies it authorized, turns a failed result into an MCP tool error (`isError: true`) and a payload into text JSON + `structuredContent` |
| `Mcp::Tool::*` | Schema + description + serialization only. **No business logic** — that goes in an operation |
| `Mcp::Operation::*` | The logic behind each tool (resolve saved filter / sources, batch lookups, feedback lookups) |
| `Vacancy::Serializer::{Summary,Detail}` | Search hit (with 300-char snippet) / full record (`include_html:` adds `description_html`) |
| `SavedFilter::Serializer::Detail` | A saved filter (`id`, `name`, `include_tags`, `include_ops`, `exclude_tags`) — what `list_saved_filters` returns and the write tools accept and return |

## Tools

| Tool | Operation | Notes |
|------|-----------|-------|
| `search_vacancies` | `Mcp::Operation::SearchVacancies` → `Vacancy::Operation::Search` | `query` (boolean expression, same parser as the search bar), `exclude`, `sources` (names or ids), `saved_filter_id`, `sort` (`newest`/`relevance`), `page`, `per_page` (≤ 100, default 20) |
| `get_vacancies` | `Mcp::Operation::GetVacancies` | up to 20 ids, order kept, unknown ids in `missing_ids` |
| `list_sources` | `Mcp::Operation::ListSources` | counts come from `Vacancy::Operation::CountBySource` (kept in `Vacancy::BankCache` until the next sync) |
| `list_saved_filters` | `Mcp::Operation::ListSavedFilters` | only the token user's filters |
| `create_saved_filter` | `Mcp::Operation::CreateSavedFilter` | `name` + `include_tags` / `include_ops` / `exclude_tags`; wraps `SavedFilter::Operation::Create` (the web form), so the name is unique per user and the new filter becomes the user's `default_saved_filter` like on the web |
| `update_saved_filter` | `Mcp::Operation::UpdateSavedFilter` | `id` + only the fields that change (omitted = kept, `[]` = cleared; new `include_tags` without `include_ops` get `and` between every tag); wraps `SavedFilter::Operation::Update` with the merged full state; also becomes the default filter |
| `delete_saved_filter` | `Mcp::Operation::DeleteSavedFilter` | `id`; wraps `SavedFilter::Operation::Destroy` (the `users.default_saved_filter_id` FK nullifies) |
| `list_feedback` | `Feedback::Operation::Index` (the web page's operation) | `sentiment`, `unread_only`, `page`; stats, `own_feedback` (never repeated in `feedbacks`), every review with its thread and `author`; replies the user had not read (own thread or threads they replied in) flagged `new: true`, then marked read |
| `get_my_feedback` | `Mcp::Operation::GetMyFeedback` | the token user's feedback with its thread, unread replies flagged `new: true` + `unread_replies` count, then marked seen; `null` when none |
| `submit_feedback` | `Mcp::Operation::SubmitFeedback` | `rating` (1–10) + `comment`; creates the user's single feedback, later calls replace it (`created: false`); wraps `Feedback::Operation::{Create,Update}` with `posted_via: 'mcp'`. See `.ai/docs/feedback.md` |
| `reply_to_feedback` | `Mcp::Operation::ReplyToFeedback` | `comment`, optional `feedback_id` (default: the user's own feedback; other ids only for admins — `FeedbackReplyPolicy`); wraps `FeedbackReply::Operation::Create`. Lookup and readable refusals are shared with `delete_feedback` (`Mcp::Operation::FeedbackLookup`) |
| `delete_feedback` | `Mcp::Operation::DeleteFeedback` | optional `feedback_id` (default: own; others only for admins); wraps `Feedback::Operation::Destroy`; thread goes with it |

Ids are hashids everywhere (`to_param`), never bare integers.

### Saved filter input checks

The web search bar always sends a consistent state, a model calling the write tools may not — and
`Vacancy::Operation::BuildSearchQuery` would silently search for something else (it splits every
tag on commas and fills missing ops with `and`). `Mcp::Operation::SavedFilterInput` therefore
refuses, with a readable `mcp.errors.saved_filter_*` message: a tag containing a comma, a tag that
`Vacancy::Operation::ParseSearchExpression` reads as more than one phrase (and/or/parentheses —
`saved_filter_tag_expression`; quotes a phrase does not need are stripped before saving), an
`include_ops` count other than `include_tags.size - 1`, and a filter with no tags at all. Op values
are checked earlier by the tool schema (`enum` of `BuildSearchQuery::OPS`). A rename alone never
re-checks the stored ops, so old web data cannot block it. Another user's filter id is reported as
unknown, like a stale one (`mcp.errors.unknown_saved_filter`). The tool descriptions carry the
matching rules (`Mcp::Tool::CreateSavedFilter::SYNTAX`) — notably that every tag must be one
phrase with all the logic in `include_ops` (the search bar renders each tag as a pill and each op as
a clickable and/or/g_or toggle, so a whole expression packed into one tag is an uneditable pill), and
that a one-word `exclude_tags` entry is a prefix match anywhere in the text, so multi-word phrases
are safer.

### How search composes

`search_vacancies` never builds Elasticsearch JSON itself: a saved filter becomes
`include_tags/include_ops/exclude_tags`, `query` becomes a `must_tags` entry (ANDed with the whole
filter expression — appending it as another tag would bind wrongly next to an `or`), `exclude` is
appended to `exclude_tags`, and `Vacancy::Operation::BuildSearchQuery` turns it all into one bool
query, adding `filter: terms source_id`.
These keyword options of `Vacancy::Operation::Search` (`per_page`, `sort`, `must_tags`,
`source_ids`) are never read from request params — only trusted callers set them.

`source_id` is an Elasticsearch field added after the index existed. On boot the ES initializer
reads the index mapping and `put_mapping`s only when a field is missing or differs from the
model's, capped at 5s
(`MAPPING_UPDATE_TIMEOUT`) so a stuck Elasticsearch master can never hold the web container past
kamal-proxy's 30s health check (a failure is logged at error level — until it succeeds the
`sources` filter matches nothing), and every sync run re-imports each listed
vacancy, so the field fills itself by the next daily sync. Until then `sources` returns only
vacancies indexed since the deploy; to fill it at once, after deploying:
`bin/kamal app exec -d staging "bin/rails runner 'Vacancy.import; Vacancy::BankCache.expire!'"`.

A changed field type or a removed field/subfield cannot be put in place (Elasticsearch rejects the
first and ignores the second, so the initializer re-puts the mapping on every boot until fixed).
`bin/rails elasticsearch:rebuild_vacancies` (`Vacancy::Operation::RebuildSearchIndex`) rebuilds the
index server-side with `_reindex` — copy to `<index>_rebuild`, recreate the index from the model's
mapping, copy back, compare document counts, delete the copy. Run it on one host while no sync runs:
`bin/kamal app exec -d staging -r web --primary --reuse "bin/rails elasticsearch:rebuild_vacancies"`.

Search results are cached per exact query, page and sort until a sync changes the bank
(`Vacancy::BankCache`, see `.ai/docs/sync_vacancies.md`), for the web and MCP alike.

Pagination: `total_entries` is the real match count, but Elasticsearch serves at most
`Vacancy::MAX_RESULT_WINDOW` (50 000) hits deep, so `total_pages` / `next_page` stop at
`Vacancy::Operation::Search.last_reachable_page(per_page)` — following `next_page` always ends.

## Adding a tool

1. Write the operation (`app/concepts/mcp/operation/…`) — it must `authorize!` (or `skip_authorize`)
   and report user-facing failures with `add_error` + `raise ActiveRecord::RecordInvalid`; messages
   live under `mcp.errors.*` in both locales.
2. Write `Mcp::Tool::<Name> < Mcp::Tool::Base`: `tool_name` (snake_case), `title`, a description
   written for the model (what it returns, when to use it), `input_schema` with
   `additionalProperties: false`, `annotations` (`READ_ONLY` for reads), and
   `def self.call(server_context:, …, **)` that only calls `run`.
3. Register it in `Mcp::Operation::Handle::TOOLS`.
4. Cover it in `spec/requests/mcp_spec.rb` through `POST /mcp` (the real path, not the class).

## Connecting Claude

**Users** connect from the user menu → *Підключити Claude (MCP)* (`McpConnectionsController`,
`resource :mcp_connection`). The modal (`McpConnection::Component::Modal`, fixed id
`mcp_connection_modal`) is re-rendered by every action as a Turbo Stream:

| Action | Operation | What it does |
|--------|-----------|--------------|
| `GET /mcp_connection` | `McpConnection::Operation::Show` | shows the modal; **never** creates a token (prefetch-safe) |
| `POST /mcp_connection` | `McpConnection::Operation::Create` | get-or-create the user's personal token |
| `PATCH /mcp_connection` | `McpConnection::Operation::Update` | regenerate it (old value stops working, `last_used_at` reset) |

The personal token is the `ApiToken` with `personal: true` (at most one per user — unique partial
index `index_api_tokens_on_user_id_personal`; `create_or_find_by!` makes double clicks safe).
Admin-issued tokens are `personal: false` and are never touched by the modal.

*Copy command* is one click even without a token: `mcp_connect_controller.ts` POSTs to
`/mcp_connection`, reads the command out of the returned stream and hands it to the clipboard as a
promise (`ClipboardItem`, so Safari/Firefox still treat it as part of the click), then renders the
stream. With a token it just copies `data-mcp-connect-command-value`.

The admin page **Admin → MCP server** (`/admin/mcp`, `Admin::Mcp::Operation::Show`, admin-only via
`McpPolicy#show?`) shows the endpoint URL, the tool list (read from `Mcp::Operation::Handle::TOOLS`)
and, for each of the current admin's own API tokens, the ready-to-run command with a copy-to-clipboard
button (`clipboard` Stimulus controller). Without a token it shows the command with an `<API_TOKEN>`
placeholder and a link to create one. Both places build the command with
`Mcp::Component::ConnectCommand` (`.text(url:, token:)` / renders the `<code>`):

```bash
claude mcp add --transport http --scope user applymate https://staging.beapply.xyz/mcp \
  --header "Authorization: Bearer <api token>"
```

Any client that can send a static `Authorization` header works the same way. claude.ai custom
connectors need OAuth, which this endpoint does not implement.
