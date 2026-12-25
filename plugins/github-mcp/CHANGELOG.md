# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [7.2.0] - 2026-12-25

### Added

- `pr_review_snapshot` read tool returning a pull request's review data as one object:
  `pull_request`, `issue_comments`, `reviews` (without pending ones), `pending_review`,
  `threads`, `commits`, and `files` with patches. `sections` limits what is fetched. A
  section that fails for a malformed response, a GraphQL error or a page limit fails the
  whole call; a failed `gh` command is answered by `fallback`. `files` fails at the
  3000-file limit and `commits` at the 250-commit limit instead of returning a list that
  may be truncated.
- A `GET` of `issues/N/comments` is now blocked by `block_api_tool_read` and
  `block_api_commands`, routing to `pr_review_snapshot` or `issue_view`.
- `pr_review_validate` read tool and shared anchor validation helpers in
  `mcp-server-gh/lib/pr_anchors.sh`. The tool reads the PR head and every files page
  (100 per page, up to 30 pages) and returns one validation result per candidate comment.
  Missing patches, unparsable hunks, absent paths at the 3000-file cap, and a `commit_id`
  other than the PR head report `unknown`, so paths beyond the cap are not called invalid.
  Multi-line ranges check endpoints only.
- `pr_threads` read tool returning normalized review threads, including threads in the
  viewer's pending review. Thread pages and each thread's comments page separately at
  100 per page with a 50-page cap per connection; a connection that still reports more
  at the cap fails instead of returning a truncated list. File-level threads carry null
  line anchors.
- `pr_thread_set_resolved` write tool resolving or unresolving a thread by GraphQL node ID.
  It requires a non-null thread payload and an `isResolved` value matching the request,
  and surfaces GitHub's `NOT_FOUND` error for an unknown thread. Pending review threads
  resolve and unresolve through the same tool.
- `pr_review_reply` accepts `thread_id` for a pending review thread. It preflights that the
  thread belongs to the viewer's pending review for that pull request, then adds the reply
  through GraphQL `addPullRequestReviewThreadReply` with the pending review ID; `comment_id`
  keeps the REST path for submitted threads.
- `pr_review_view` read tool returning one normalized review with its inline comments.
  Without `review_id` it reads the viewer's pending review and fails when none exists.
  Pending reviews read comments through GraphQL `reviewThreads` filtered to state
  `PENDING`; submitted reviews read the review through the PR-scoped REST endpoint and
  its comments from paginated PR-wide `GET /pulls/N/comments` (100 per page, 50-page
  cap) filtered by `pull_request_review_id`. A review-scoped REST comments read is not
  used because it returns null anchors. The opt-in `block_api_commands` gh hook and the
  `api_read`/`api` rules route `pulls/N/reviews/ID` and `pulls/N/reviews/ID/comments` to
  `pr_review_view`.
- `pr_review_draft` write tool creating or updating the viewer's pending review draft
  on a pull request. Without a pending review it creates one with its body and all new
  threads in a single GraphQL `addPullRequestReview` mutation; a new draft requires a
  non-empty body. With an existing draft, mutations run in order: body update, existing
  comment updates, new threads, and deletions of comments missing from the input when
  `delete_missing` is true. Preflight checks the PR-scoped draft, pending state, comment
  ids, input shape, and new anchors before the first mutation. A failed mutation stops
  without rollback; the re-read after writes is returned, and a failed re-read reports
  that writes were applied. A pending review created without a body cannot receive a
  body later; a body update reaches GitHub and fails with `Could not edit a review with
  a missing body.` Clearing a draft body makes later body updates fail until the draft
  is deleted and recreated. Orphan pending drafts are not cleaned up automatically;
  `pr_review_delete` removes one.
- `pr_review_delete` write tool deleting a pending review through GraphQL
  `deletePullRequestReview`. It requires a pending review on the pull request and a
  non-null deleted review payload with the requested node id; GitHub's refusal of a
  submitted review is surfaced.
- `pr_review_submit` accepts `review_id` to submit an existing pending review through
  `POST /pulls/N/reviews/ID/events`, with an optional body override. `request_changes`
  requires a non-empty effective body from the argument or the draft; the response must
  carry the event's expected state. `review_id` cannot be combined with `comments`.
  With `comments`, every new anchor is validated against the PR head before posting;
  invalid or unknown anchors and a non-head `commit_id` are refused with the validation
  report and no POST; previously a non-head `commit_id` was passed through.
- The `api` tool blocking rules route `POST pulls/N/reviews/ID/events` and GraphQL
  `submitPullRequestReview` to `pr_review_submit`, `DELETE pulls/N/reviews/ID` and
  `deletePullRequestReview` to `pr_review_delete`, and GraphQL `addPullRequestReview` and
  `addPullRequestReviewThread` to `pr_review_draft`; `POST pulls/N/reviews` routes to
  `pr_review_draft` or `pr_review_submit`.

### Fixed

- `pr_review_draft` now validates new anchors against the commit the draft
  targets: the pending review's commit for updates and the PR head for creation.
  A target commit other than the current PR head is reported `unknown` and
  refused before any mutation.
- GraphQL `deletePullRequestReviewComment` is now routed by the `api` blocking
  rules to `pr_review_draft` when `block_api_tool_write` is enabled.
- `pr_threads`, `pr_review_view`, `pr_review_submit`, `pr_review_draft`, and
  `pr_review_validate` no longer fail when accumulated JSON exceeds the system's
  size limit for a command argument.

## [7.1.0] - 2026-12-22

### Added

- Both MCP servers and the enforcement hooks now resolve the configuration file through
  `shared/config-resolve.sh`. A linked worktree with no local file inherits a gitignored
  `.mcp-gh-tooling.json` from the main checkout reported by the first
  `git worktree list --porcelain` record when that record is not `bare` and its path has a
  `.git` entry. Relative and absolute `gitdir:` pointers are accepted. Any local config
  takes precedence, including a lower-priority editor or root location in the worktree over
  a higher-priority host location in the main checkout, and results never merge. Bare
  repositories, modern submodules, and `--separate-git-dir` checkouts whose git directory is
  not named `.git` do not inherit; one literally named `.git` is reported like a main checkout
  and does inherit. Local config still works, and `MCP_GH_TOOLING_CONFIG` selects a file
  explicitly. `core.worktree`
  redirection is not modeled, and a failed git call searches the anchor as-is with no
  fallback.
- Hooks now honor `MCP_GH_TOOLING_CONFIG` and editor configuration directories and resolve the same
  locations in the same priority order as the servers.
- The Codex plugin manifest forwards `MCP_GH_TOOLING_CONFIG` to both MCP servers through `env_vars`.

### Changed

- Discovery starts at the git worktree root for an anchor inside a git checkout. **Breaking for**
  checkouts that keep a config outside the searched host, editor, and root locations: a file such as
  `packages/foo/.mcp-gh-tooling.json`, read by a server launched in `packages/foo`, is no longer
  found unless `MCP_GH_TOOLING_CONFIG` selects it. When git fails or is unavailable, discovery
  searches the anchor as-is.
- A relative `MCP_GH_TOOLING_CONFIG` value in the servers resolves against the server's project
  anchor rather than the process working directory. The anchor is an explicit `PROJECT_ROOT`, then
  a non-empty `CLAUDE_PROJECT_DIR` unless `GITHUB_MCP_HOST` is `pi` or `codex`, then the startup working
  directory. `PROJECT_ROOT` remains the base for relative `log_file` paths, which can differ from
  the config search root.
- Without `PROJECT_ROOT`, config discovery in the servers now uses a non-empty `CLAUDE_PROJECT_DIR`
  as its anchor unless `GITHUB_MCP_HOST` is `pi` or `codex`, instead of the startup working directory.
  Outside git, discovery searches that anchor as-is.
- In hooks, `GITHUB_MCP_HOST` of `pi` or `codex` now takes precedence over a stale
  `CLAUDE_PROJECT_DIR`. Otherwise a non-empty `PLUGIN_ROOT` in the Codex hook environment selects Codex,
  then a non-empty `CLAUDE_PROJECT_DIR` selects Claude Code, and Codex is the fallback.
- A missing `MCP_GH_TOOLING_CONFIG` file yields no configuration and no discovery fallback: servers
  log a warning and hooks write it to stderr before using defaults. The pi extension surfaces hook
  stderr only in a block reason, so session-start and allowed calls do not show it. An empty value
  counts as unset.

### Fixed

- `comment_edit` accepts `body: ""` to clear a submitted review summary. It used to reject the empty
  string as a missing `body`, so an `api` call that `block_api_tool_write` redirected to it could not
  clear the summary.
- `comment_edit` sends `body` with its trailing newlines. It used to strip them.
- On pi, the SessionStart directive now tells the model to look up a tool's input schema with
  `describeTool(...)` in a `codemode` script before the first call. pi declares no signature for
  these tools up front, so the model could guess parameter names that fail validation.
- The `gh` command hook parses the Bash command line instead of matching its raw text. It applies
  the existing blocking rules to `gh` commands inside command substitutions, backticks, process
  substitutions, subshells, brace groups, function bodies, loop, `if` and `case` bodies, and
  substitutions in unquoted heredocs. It checks commands after `&`, `|&`, leading redirections and
  `NAME=value` assignments, and recognizes quoted command words. Literal `gh` text in arguments,
  comments and heredoc bodies doesn't trigger a block on its own.
- With `block_api_commands: true`, `gh api` rules match the positional endpoint, not option values.
  The hook reads method and body flags per command, including short flag clusters.

## [7.0.0] - 2026-12-21

### Added

- The write server's `api` tool takes a `body` parameter, an object or a JSON string, that it sends
  to `gh api` on stdin through `--input -`. It covers REST writes that need a JSON payload and
  GraphQL queries and mutations at endpoint `graphql`. When a non-empty `body` is set and `method` is
  omitted, the tool and both API gates resolve the request method to POST. `api_read` takes no body
  and stays GET-only. The write hook and server gate also inspect the body's `query` field at
  endpoint `graphql` and block mutations whose root field has a dedicated write tool; queries and
  other mutations stay allowed.
- The read and write servers enforce `block_api_tool_read` and `block_api_tool_write` themselves.
  A blocked `api_read` or `api` call returns the block message as an error result without running
  `gh`, so MCP clients that run no plugin hooks are covered too. Both flags still default to
  `false`, and `enforce_mcp_tools: false` turns the server check off as it does the hook.

### Fixed

- A failed `gh` call can now return an empty `fallback` as a successful result. Fallback text
  such as `-n` is returned literally. `fallback` now also applies when one of these `gh` lookups
  fails: the organization's issue types or issue fields in `issue_type_set` and `issue_field_set`,
  the `gh repo view` organization lookup in `issue_schema`, the project list in `project_item_add`
  and `project_status_set`, and a tag's commit SHA in `release_list` with `resolve_sha: true`. A
  project title that matches no project now returns an error even when `fallback` is set.
- The `gh` and API blocking hooks pass command text through a here-string instead of a pipeline into
  `grep -q`, removing a `pipefail` race where an early match could fail the pipeline and let a
  blocked call through.
- `issue_close` with `reason: "not_planned"` now closes the issue as not planned. It passed the value
  to `gh issue close --reason` unchanged, and `gh` rejected it before any request was sent. It also
  accepts `reason: "duplicate"`; any other reason string fails with an error naming the three
  accepted values.
- `max_lines`, `tail_lines`, and grep context counts accept whole-valued JSON numbers such as
  `2.0`, and non-integers fail with an error instead of an ignored Bash arithmetic error.
- `api_read` and `api` now use `fields` to select comma-separated JSON fields (e.g. `id,created_at`) from an object response or from each object in an array response. Previously the value went to `gh api --jq` unchanged, so the comma-separated form failed. When `fields` and `jq_filter` are both set, `jq_filter` applies to the selected fields and `gh` receives one `--jq` expression. Empty field names fail before `gh` runs. **Breaking for** callers that passed a jq expression in `fields` to `api` or `api_read`: pass it in `jq_filter` instead.
- Issue-targeted write tools refuse a pull request number instead of acting on the pull request.
  `issue_close` used to close the pull request, ignore `reason`, and post `comment` first. The
  refusal covers `issue_close`, `issue_edit`, `issue_reopen`, `issue_comment`, `issue_type_set`,
  `issue_field_set`, and the `type: "issue"` calls of `label_add`, `label_remove`, `assignee_add`,
  `assignee_remove`, `project_item_add`, and `project_status_set`. Each check reads the issue first,
  and a failed lookup skips the write; the error names the matching `pr_*` tool or `type: "pr"`
  where one exists.
- `project_list`, and the project name lookup of `project_item_add` and `project_status_set`, now
  pass `--limit 1000` to `gh project list`. gh returned only the first 30 projects by default, so
  `project_list` dropped the rest without notice and a project name beyond them failed as not found.
- `project_view` now includes field definitions and single-select options under `fields`, fetched
  with `gh project field-list --limit 100`. Previously, `fields` held only `gh project view`'s
  `{"totalCount": N}` metadata. **Breaking for** callers that read `fields.totalCount`: use the
  `fields` array length for the number of fields returned. A failure of either command fails the
  call or returns `fallback`; `gh project view` metadata is not returned on its own.
  With `enforce_mcp_tools` enabled, the Bash hook blocks `gh project field-list` and suggests
  `project_view`.
- `project_status_set` now runs `gh project item-edit <number> --owner <owner> --url <item URL>
  --field Status --value <status>` and lets gh resolve the item and the status option. It used to
  find the item in `gh project item-list`, which returned only the first 30 items, so items further
  down a project failed as not found. It also passed the project number to `--project-id`, which
  expects the project's node ID. An unknown status or an item outside the project now fails with
  gh's error. With `type: "issue"` the tool reads the issue first and refuses a pull request
  number, as the other issue-targeted write tools do. **Breaking for** hosts on gh below 2.97.0:
  `project_status_set` needs the name-based `item-edit` flags added in that release.
- The `api_read` and `api` endpoint rules (`block_api_tool_read`, `block_api_tool_write`) match the
  endpoint path, without its query string and fragment, and anchor each exact route at its end.
  Text in a query string, such as `search/issues?q=repos/O/R/pulls/1/comments`, no longer blocks the
  call. A single review (`pulls/N/reviews/ID`) and a review's own comments
  (`pulls/N/reviews/ID/comments`), which no dedicated tool covers, are no longer blocked as
  `pr_reviews`; `pulls/N/comments` and `pulls/N/reviews` stay blocked. The labels rule matches only
  `repos/O/R/labels`, so `search/labels` stays allowed; `git/trees/` and `contents/` still match
  nested paths. The `block_api_commands` hook applies the same GET and route boundaries to `gh api`
  reads, so a single review, review-scoped comments, release assets, and write methods pass.
- A malformed or unreadable `.mcp-gh-tooling.json` now fails with an error naming the file
  instead of silently falling back to defaults: the hooks exit with an error, both servers exit at
  startup, and the server-side API gate refuses the call. The file must hold exactly one JSON
  object. **Breaking for** projects whose config is not one JSON object.
- Block suggestions now carry the server-qualified name for every listed tool, not only the first,
  so a combined suggestion reaches each host correctly spelled: Claude Code with the
  plugin-qualified name and pi as codemode calls.

### Changed

- CI runs ShellCheck 0.12.0 with the new optional `require-double-equals` check enabled; `.github`
  scripts compare strings with `==`.
- `shared/mcpserver_core.sh` is vendored from [shopwareLabs/bash-mcp-sdk](https://github.com/shopwareLabs/bash-mcp-sdk) `v7.0.0`, up from `v5.2.0`. **Breaking for** hosts on bash 4.1–5.0: the SDK now requires bash 5.1 or newer and refuses to start below it. The validator now enforces nested schemas and `oneOf` and rejects inputSchema keywords it does not implement, so `pr_review_submit.comments` rejects a string `line` and a missing nested required field before the tool runs. A successful tool result carries stdout alone; non-empty stderr is logged at `WARN` instead of joining the result.
- Both servers declare the empty `resources` capability (`"resources": {}`), so `resources/list` and `resources/templates/list` answer with empty lists instead of `-32601`.
- Tool schemas tightened: `pr_review_submit.comments` items reject unknown keys and require `start_side` when `start_line` is set; `issue_field_set.values` accepts only strings, numbers, and arrays of strings; label arrays reject empty or whitespace-only names; `api_read.method` is restricted to `GET`, matching what the tool already accepts.
- The `pr_comments` and `pr_reviews` tool descriptions and `REFERENCE.md` state that an inline
  comment's `position` is a diff-relative index within the file's diff, not a file line number, and
  that review objects carry no `position`. The `pr_review_submit` reference and the SessionStart
  write section tell the agent to submit inline review comments through `pr_review_submit` with its
  `comments[]` parameter and never to hand them to the user to paste. The `pr_review_reply`
  reference now points at `pr_comments` for the parent comment ID.

## [6.0.0] - 2026-12-19

### Added

- `comment_edit` write tool. Edits the body of an existing comment, given the comment's URL: an
  issue or PR conversation comment, an inline review comment (including one in your own unsubmitted
  review), or a review summary. Commit comments and Discussions comments are not supported. The URL
  can be written with or without `https://github.com/`, can carry a notification link's `?query`, and
  can point at a comment shown in the Files, Changes, or commit view of a PR. `REFERENCE.md` lists
  the exact forms.
- `comment_edit` refuses to edit a submitted comment written by someone else unless you pass
  `allow_other_author: true`, and refuses a comment that does not belong to the issue or PR named in
  the URL. Every failure comes back as a tool error; an edit that GitHub
  accepts but answers without a URL is also an error, and says the comment may already hold the new
  body.
- The `api` write tool (under `block_api_tool_write`) and raw `gh api` calls (under
  `block_api_commands`) that edit a comment now redirect to `comment_edit`, and the block messages
  for `gh pr comment` and `gh issue comment` name `comment_edit` for editing an existing comment.
- The npm package ships the `setting-up-github-mcp-extension` skill through `pi.skills`, so pi
  loads the setup skill from the same package without a second extension. The optional
  `github-mcp-extension-setup` plugin now also works on Codex and is listed in the Codex
  marketplace.

### Changed

- The oldest supported pi release is now 1.5.1, previously 1.0.0. **Breaking for** pi users on a
  release older than 1.5.1: the package still installs there, because its peer range is `*`, but
  CI no longer tests those releases.
- On pi the extension registers both servers with codemode exposure, previously deferred exposure with
  the tools loaded through `tool_search`. The model calls the tools from scripts of pi's `codemode`
  tool instead of loading them with `tool_search`, which added their declarations mid-session and
  invalidated the prompt cache on providers that cannot add tools in place (#27). The pi block
  message names the tool to use as the call form `tools.mcp__gh_tooling__<tool>(...)` or
  `tools.mcp__gh_tooling_write__<tool>(...)` in a `codemode` script, and its hint writes tool names
  that contain an underscore the same way. A failed call reaches the script
  as a returned value with `"isError":true`, or as a rejected call. **Breaking for** pi setups with
  `"autoEnableCodemode": false`: the tools are unreachable there unless `codemode` or `tool_search`
  is active through another setting or server. Before, `tool_search` loaded them.
- The block message carries only instructions. It no longer mocks the model or ends with a list of
  reasons to use MCP tools.

### Fixed

- `commit_pulls` now sends a valid `jq` filter to `gh`. Bash ended the inline default
  filter at the object literal's first `}`, which turned the default's closing `}]` into `]}`, and
  the same `]}` was appended to a caller-supplied `jq_filter`. The default is now assigned outside
  that expansion, and `jq_filter` is applied once by `gh` rather than a second time on the already
  filtered output.
- Tool results no longer include what `gh` prints on stderr next to a successful command's
  stdout. `gh` 2.108.0 prints a hint to listen for events instead of polling after commands such
  as `gh pr view`, `gh pr create`, `gh run view`, and `gh api` reads of a pull request, when it
  detects an agent caller. That hint became part of the result, and a `pr_view` with `fields` and
  `jq_filter` failed with a jq parse error (#31).
- A write tool whose `gh` command prints nothing on stdout returns what `gh` printed on stderr, so
  `pr_close`, `pr_reopen`, `pr_ready`, `issue_close`, and `issue_reopen` still report `gh`'s
  confirmation, or that the pull request or issue already had that state, and `pr_merge` reports
  notices such as "already merged". This now also holds with `suppress_errors`, which used to make
  these results empty.
- `project_status_set` finds the item when `gh project item-list` prints a notice on stderr.
  Before, the notice made the item list unreadable and the tool reported the item as not in the
  project. When `gh project item-list` fails, the tool now returns `gh`'s error, or `fallback`,
  instead of reporting the item as not in the project, which pointed the agent to the wrong fix.

## [5.0.1] - 2026-10-03

### Fixed

- `search`, `search_repos`, and `search_commits` now pass each word of `search` to `gh` as its own
  keyword. Before, the whole expression went to `gh` as one argument, and `gh` turns an argument
  with whitespace into one quoted phrase, reading any text before its first `:` as a qualifier name:
  `timeout hang` searched for the phrase `"timeout hang"`, and `is:open timeout hang` became
  `is:"open timeout hang"`. A double-quoted span such as `"exact phrase"` or
  `label:"good first issue"` stays one term, with tabs and newlines inside it turned into spaces. A
  `search` with an unbalanced double quote fails before `gh` runs, and so does a `search` without
  words for `search` and `search_commits`; `search_repos` then searches by its filters alone.
  `REFERENCE.md` lists the forms `gh` cannot pass through, such as a negated phrase.
- `search`, `search_repos`, `search_commits`, and `search_code` now put the search after `--`, so a
  search that starts with `-`, such as `-label:bug crash` or the code `->getId(`, is no longer read
  as a `gh` flag. `search_code` still sends the whole search as one exact-text phrase.
- `issue_view` with `with_comments: true` and `pr_view` with `comments: true` now return the
  issue or PR (title, state, labels, body, and the other fields gh prints), followed by a
  `--- comments ---` (issue) or `--- comments and reviews ---` (PR) line and the comments, or only
  the issue or PR when it has none. Before, they returned only the comments, and nothing for an item
  without comments: run without a terminal, `gh issue view --comments` and `gh pr view --comments`
  print the comments alone. The tools now make one call for the item and a second with `--comments`;
  a failed second call fails the tool call, or returns `fallback` when set. A warning gh prints on
  stderr stays out of the result. `max_lines` now counts the item and its comments together, where
  before it applied to the comments alone. `REFERENCE.md` lists the known limits of the two calls.
- In pi, `tool_search` now ranks the requested gh-tooling tool first for most exact-name queries,
  such as `issue_view` (before: 5th). Names that share terms with another tool can still rank 2nd to
  5th: `search`, `repo_file`, and with the write server `pr_comments`, `pr_reviews`, and
  `pr_comment`. pi adds each server's description and instructions to every one of its tools' search
  text, and the old texts repeated the words the tools are named after. The descriptions and the
  server instructions now use none of those words (the instructions are not sent by the current SDK
  yet). The pi directive now tells the model to search with `limit: 1` and to search again when a
  different tool loads; most lookups now load one tool instead of up to eight, and each of the names
  listed above takes one more search per place it ranks below first.
- The shared tool directive now lists `release_list`, which was missing (affects every host).
- An invalid `grep_pattern` now fails the tool call with `Error: Invalid grep_pattern` before `gh`
  runs, so `run_logs` and `job_logs` no longer download a log and `search_code` no longer spends a
  search request first. Before, grep's exit status was discarded and the call succeeded, returning
  grep's error message as the tool's output.
- Checking a `jq_filter` no longer runs it. A filter such as `until(.done; .next)` hung the call, and
  a valid filter that halts with exit status 3 and the text `compile error` was rejected.
- `issue_schema` called without `org`, `owner`, or a repository now reports why
  `gh repo view` could not supply the organization (for example an authentication failure),
  instead of only saying that `org` is required. `suppress_errors: true` leaves gh's message out.
- With `block_api_tool_read: true`, a GET of `repos/OWNER/REPO/issues/N` through `api_read` is
  now blocked with a pointer to `issue_view`, or to `pr_view` for a pull request number; the same
  applies to the write server's `api` tool under `block_api_tool_write: true`. Before, it went
  through. The rule matches the path only, so a query string or a fragment does not get past it and
  an issue path inside another endpoint's query does not trigger it. Sub-resources of an issue
  without their own tool, such as `issues/N/timeline`, stay allowed. `issue_view` does not return
  `closed_by`, `author_association`, or the lock state, so those are not available while the block
  is on. `search/code` stays allowed, because `search_code` sends its search as one exact phrase and
  has no form for separate keywords, `OR`/`NOT`, or `path:`.
- `search_code` and `search_commits` now search the repositories of an explicit `owner` when a
  default repo is configured. Before, the default repo replaced `owner`, so these tools could not
  search outside it. `owner` together with a bare repo name in `repo` now searches `owner/repo`,
  the split form the other tools accept; before, the bare name failed as not `owner/repo`. An
  `owner` passed with an `owner/repo` value in `repo` must name the same owner, and an `owner` that
  is not a single user or organization login is rejected before `gh` runs.
- `sub_issue_add`, `sub_issue_remove`, `project_item_add`, and `project_status_set` now reject a
  `repo` that is not in `owner/repo` form before any GitHub call. Before, `acme/app/extra` was read
  as owner `acme` and repository `extra`, or built a wrong item URL.
- Under `suppress_errors: true`, a failed call now returns no error text on every tool. Tools built
  on `gh api` returned the HTTP error's JSON body, which gh prints on stdout, as the result, and the
  project and issue-schema write tools returned gh's message when looking up a project, a status,
  or the organization's types or fields failed.
- `workflow_jobs` now fails the call, or returns `fallback`, when fetching any run's jobs fails or
  gh's output cannot be read. Before, it left that run out and returned the rest as if complete.
  It also reads every page of a run's jobs. Before, only the first page reached the result.
- gh's stderr no longer ends up in a value a tool parses from gh's stdout: the issue node IDs of
  `sub_issue_add` and `sub_issue_remove`, the head SHA `pr_review_submit` fetches, the project and
  status listings of the project tools, the organization's types and fields for `issue_type_set` and
  `issue_field_set`, and the run jobs of `workflow_jobs`. A gh warning on a successful call
  corrupted the value.
- A GitHub `url` naming only an owner, such as `https://github.com/acme`, is now rejected. Before,
  it resolved to owner `acme` and repository `acme`.
- The project-not-found and status-not-found errors of `project_item_add` and `project_status_set`
  now separate the listed names with `, `. Before, the separator alternated between `,` and a space.

## [5.0.0] - 2026-10-02

### Added

- github-mcp runs in [pi](https://pi.dev) as a pi package. `plugins/github-mcp/pi/index.ts` is a pi
  extension that registers the same two MCP servers, runs the same SessionStart directive script,
  and runs the same `check-gh-tools.sh`/`check-api-tools.sh` gates through `pi/gate.ts` in place of
  Claude Code's and Codex's PreToolUse hooks. The repository root is now also the npm package
  `@shopwarelabs/github-agent-tools`, installable with `pi install npm:@shopwarelabs/github-agent-tools`
  or `pi install git:github.com/shopwareLabs/github-agent-tools`, and published to the npm registry
  by `.github/workflows/npm-publish.yml` on a pushed release tag.

### Changed

- `.pi/.mcp-gh-tooling.json` is a new config location, checked by the MCP servers and the
  enforcement hooks on all three hosts, ahead of the project root. Claude Code and Codex now also
  consult it: when it exists alongside a `.claude/` or `.codex/` file, the active host's own
  directory still wins, but `.pi/` now ranks ahead of the project-root fallback for every host.
  **Breaking for** Claude Code and Codex projects that have both a `.pi/.mcp-gh-tooling.json` and a
  project-root `.mcp-gh-tooling.json` but no file in `.claude/` or `.codex/`: the `.pi/` file now
  applies instead of the root file.

## [4.3.0] - 2026-10-02

### Fixed

- A cancelled `repo_file` or `search_code` download with `download_to` no longer leaves its `<file>.partial.*` sibling next to the destination. The file is now created with `noclobber` in the tool's own shell rather than via `mktemp`, whose `$()` subshell created the file well before anything could name it in a trap, and an `EXIT` trap installed before the file exists removes it on the SIGTERM a cancelled call's process group receives. Two cases still leave an empty or partial sibling: a SIGTERM landing on the single assignment that records the new file's name, and a call killed with SIGKILL. The partial file's mode now comes from umask rather than `mktemp`'s fixed `0600`, so the renamed destination ends with an ordinary file mode.
- `search_code` with `download_to` no longer writes gh's own stderr into a downloaded file. `_gh_download_file` redirected gh's diagnostics into the destination alongside its body, so a warning on an otherwise successful download became part of the file's contents; stderr is now captured apart from the body, a warning on success is logged instead, and a failure's captured text is returned in the tool's error message. `repo_file`'s own download path already separated them and is unaffected.
- A missing or unreadable tools list stops the server at startup again. Removing `_gh_unset_undeclared_tools` (see Changed, below) also removed the startup `jq` read it incidentally did over the tools list; the protocol layer reads that list lazily, once per `tools/list` or `tools/call` request, so nothing else caught a corrupt or absent list before the first call, and the server started cleanly only to fail every `tools/list` and `tools/call` request. A dedicated startup check restores the refusal, naming the file, and applies the protocol layer's own rule that the file holds exactly one JSON object.

### Changed

- `shared/mcpserver_core.sh` is vendored from [shopwareLabs/bash-mcp-sdk](https://github.com/shopwareLabs/bash-mcp-sdk) `v5.2.0`, up from `v5.0.0`. The restriction to declared tools now lives in the protocol layer, which also stops an executable named `tool_<name>` on `PATH` and a `tool_<name>_cancel` hook from being called as a tool, so `_gh_unset_undeclared_tools` is removed. v5.1.0 chains an `EXIT` trap set before the server starts into its teardown; these servers set none, so that change does not reach them. Every tool a server declares is unaffected.

## [4.2.0] - 2026-09-13

### Security

- A server now runs only the tools its own tools list declares. Tool calls resolve to a shell function by name, and `api.sh`, `label.sh`, and `project.sh` are shared by both servers, so every tool one server sourced for the other was callable on it. That put `label_add`, `label_remove`, `project_item_add`, `project_status_set`, and `api` — which takes any HTTP method — on the read server, which is always active and needs no configuration. `enable_write_server` gated what `tools/list` advertised and nothing else, so those five write tools ran against the authenticated `gh` CLI whether or not the write server was enabled. An undeclared tool also has no schema, and argument validation treats a missing schema as nothing to check, so all of them ran with their arguments unvalidated; combined with the unguarded numeric comparisons in `_gh_post_process`, a crafted `max_lines` reached bash arithmetic evaluation and executed a command inside the server process. Tools not declared by the running server are now removed from dispatch at startup and answer `Tool not found`. **Breaking for callers** who reached a write tool through the read server, or any tool through the write server while it was disabled: both now refuse. Every tool a server declares is unaffected.

### Fixed

- `repo_file` and `search_code` with `download_to` write to a sibling file and rename it once the body is complete. Both wrote straight to the destination, so a call interrupted partway left a truncated file that reads as a complete one — reachable for the first time now that a cancelled call has its process group killed mid-write. A failed download also no longer removes an existing file at that path, and `search_code` no longer leaves the GitHub API's error text on disk as the file's contents.
- The write server no longer writes its own empty tools list at startup. The file was created with a `mktemp` template whose placeholder was not at the end of the name, so every server on the machine shared one fixed path, and its cleanup ran from an `EXIT` trap the protocol layer replaces. A shipped `mcp-server-gh/tools-empty.json` takes its place.

### Changed

- `shared/mcpserver_core.sh` is vendored from [shopwareLabs/bash-mcp-sdk](https://github.com/shopwareLabs/bash-mcp-sdk) `v5.0.0`, up from `v3.0.0`.
- **The servers now require bash 4.1+ and jq 1.7+, and refuse to start below either.** Both floors were already the protocol layer's documented requirements, and a server below them started anyway: on bash 3.2 it died with `{_MCP_LIFELINE_FD}: not found` before speaking, and on jq 1.6 it ran while silently skipping part of the argument validation its schemas declare. A refusal now names the requirement, the version found, and the install command for the platform. **This stops servers that start today.** macOS ships bash 3.2 as `/bin/bash` and no install replaces it, so a Mac needs a newer bash ahead of `/usr/bin` on the `PATH` the MCP host launches the server with — and a host started from the desktop reads no shell profile, so that is not necessarily the `PATH` your terminal has.
- Cancelling a tool call now stops the work. `notifications/cancelled` was previously ignored, so a cancelled `run_logs` or `search_code` ran its `gh` command to completion; the call's process group is now signalled and the command stops. No configuration or tool change was needed for this.
- A malformed request no longer ends a server. A line carrying more than one JSON document, a document that is not an object, a `tools/call` whose `params` is not an object, and a request whose `id` is neither a string nor an integer are each answered and the server keeps reading. Any one of them previously stopped it with no response, leaving every later request unanswered.

## [4.1.0] - 2026-09-04

### Changed
- `shared/mcpserver_core.sh` is now vendored from [shopwareLabs/bash-mcp-sdk](https://github.com/shopwareLabs/bash-mcp-sdk) `v3.0.0`, up from `v2.0.0`. `.mcp-sdk.lock` records the release and the file's hash, and the vendored copy is byte-identical to `lib/mcpserver_core.sh` at that tag.
- Tool-call argument validation now enforces declared `minimum`, `maximum`, `exclusiveMinimum` and `exclusiveMaximum` bounds against number-valued arguments. Bounds were previously read by nothing, so a schema declaring one stated a constraint the protocol layer did not hold. Diagnostics still report the most fundamental defect first, in the order missing, unknown, type, pattern, range, items, enum. **Breaking for callers:** the shipped schemas carry 41 `minimum` declarations and one `maximum`, and all of them now bind. `max_lines`, `tail_lines`, `limit`, `line_start` and `line_end` declare `minimum: 1`; `grep_context_before` and `grep_context_after` declare `minimum: 0`; `workflow_jobs.limit` declares `maximum: 50`. A value outside those bounds returns an `isError` result naming the parameter and the bound instead of failing downstream or passing silently — `max_lines: 0` disabled truncation indistinguishably from omitting the parameter, `release_list` with `limit: -1` reached `gh` as `per_page=-1`, and `workflow_jobs` with `limit: 999` sent the request the cap exists to prevent. No shipped default falls outside its own bounds, and every parameter carrying one is integer-typed, so a call already within range is unaffected. No schema declares an exclusive bound.
- A declared `integer` is now decided from the number as jq renders it as well as from its double value. At or above 2^52 the spacing between doubles reaches 1, so a fractional literal such as `4503599627370496.5` was already whole once converted and passed the check; it is now refused. A rendering that carries an exponent keeps the double-based verdict.

## [4.0.3] - 2026-09-04

### Fixed
- `job_logs` works again against gh 2.97.0 and newer. That release made `gh api` refuse to print a raw non-JSON body containing terminal escape sequences unless `--allow-escape-sequences` is passed, and the refusal is not tied to a TTY, so it fired inside the servers' command substitutions and broke `job_logs` for every CI job whose log carries ANSI colour — which is nearly all of them. `api_read` and the write server's `api` failed the same way on raw endpoints, as did `repo_file` on a file containing escape bytes. JSON endpoints were never affected, which is why `job_view` and `job_annotations` kept working, and `run_logs` was never affected because it shells `gh run view --log-failed`. The flag is now passed at the four `gh api` call sites that can return a raw body, after a one-time check of `gh api --help`: a gh older than 2.97.0 rejects the flag as unknown and has no such refusal, so it is omitted there.
- `pr_view`, `pr_list`, `run_view`, `run_list`, `issue_view`, `issue_list`, and `search` now reject a `jq_filter` passed without `fields`. Those seven add `--json` only when `fields` is set, so a filter given on its own ran against gh's human-readable summary and produced a jq parse error naming neither the cause nor the remedy. The call is refused before it is made, with an error naming both parameters and a `fields` value that works for that tool. `issue_view` is exempt under `with_field_values: true`, which yields JSON on its own. `search_code`, `search_repos`, and `search_commits` always send a default field set and are unaffected.

- `search_code` works again without an explicit `fields`. Its default field list asked gh for `textMatch`, which is not a field gh knows: `gh search code --json` accepts `path`, `repository`, `sha`, `textMatches`, and `url`, and rejects anything else with `Unknown JSON field`. Every `search_code` call that relied on the default failed before it reached the API, while a call passing `fields` explicitly worked. The default now asks for `textMatches`.

### Changed
- `job_logs`, `repo_file`, and the `api_read` / `api` escape hatches strip terminal escape sequences from the text they return. Passing `--allow-escape-sequences` alone would put raw escape bytes into a tool result the host renders in a terminal, which is what gh's refusal guards against; stripping keeps that guarantee and makes the log greppable, so `grep_pattern`, `max_lines`, and `tail_lines` now see the words rather than the colour codes wrapped around them. `repo_file` with `download_to` writes the file's bytes unchanged.

## [4.0.2] - 2026-09-03

### Fixed
- `label_list`, `project_list`, and `project_view` now apply `jq_filter` as a jq expression. The three call sites passed the filter to `_gh_post_process` in the `grep_pattern` slot, so a valid filter ran as a `grep -E` pattern against the JSON text and usually returned an empty success instead of the filtered result. Every other JSON tool already passed the filter in the correct position; each of the three tools gains a test asserting that a filter transforms the output. ([#2](https://github.com/shopwareLabs/github-agent-tools/issues/2))

## [4.0.1] - 2026-09-03

### Fixed
- Write tools no longer accept unknown parameters. All 25 schemas in `tools-write.json` now set `additionalProperties: false`, so a misspelled or unsupported field — `body_file` on `pr_edit`, say — returns an error naming the allowed parameters instead of being dropped in silence while the rest of the call succeeds. The read server has always behaved this way; every write tool's declared properties were audited against the argument keys its function reads, so no previously working call is affected. ([#1](https://github.com/shopwareLabs/github-agent-tools/issues/1))

## [4.0.0] - 2026-09-03

### Added
- `issue_schema` read tool. Returns an organization's issue types and issue fields in one call, with the options of every single-select field, so an agent can look up the exact names before setting an issue's type or field values. The organization is resolved from `org`, `owner`, a repository parameter, the configured default repo, or the current clone. `type` and `field` each match one name case-insensitively and narrow only their own list; a name that matches nothing is an error rather than an empty list. Backed by `orgs/{org}/issue-types` and `orgs/{org}/issue-fields`.
- Dedicated-tool enforcement for `orgs/{org}/issue-types` and `orgs/{org}/issue-fields` in `check-api-tools.sh`, active when `block_api_tool_read` is enabled.
- `issue_type_set` write tool. Sets an issue's type by name, or clears it with `null`. The name is matched case-insensitively against the organization's types and sent in its canonical spelling; an unknown name fails before the write, listing the available types.
- `issue_field_set` write tool. Replaces an issue's field values with the given `values` object, keyed by field name — a field left out is cleared, and `{}` clears them all. Field and option names resolve to IDs against the organization's schema, and each value is checked against its field's data type (option name, array of option names for multi-select, `YYYY-MM-DD`, number, string) before the request, because GitHub reports an unknown field ID as a wrong option name. The response repeats the resulting values in the same shape the parameter takes — keyed by field name, with option names rather than option IDs — so it can be edited and sent back as the next call's `values`.
- `with_field_values` on `issue_view`. Returns the issue's type name and its field values as `{"type": ..., "field_values": {...}}`, keyed by field name and reporting select options by name. `gh issue view` exposes neither the type by default nor the field values at all, and the REST issue reports a single-select as an option ID while writes take the option name, so this is the read that pairs with `issue_field_set`: read the object, change an entry, pass the whole object back. Output is always JSON; `fields` adds gh's own fields to the same document, and `with_comments` is refused alongside it because that output is text.
- `pattern` constraints on the repository and organization parameters of the three new tools: `issue_type_set.repo` and `issue_field_set.repo` carry the `owner/repo` shape that `_gh_validate_repo` enforces, and `issue_schema.org` and `issue_schema.owner` carry the login shape that `_gh_validate_org` enforces. The vendored SDK enforces `pattern` on string values, so a malformed repository or organization is now rejected before dispatch; the tool functions validate these values as well, which is what still holds for a call that reaches them another way. `issue_schema.repo` is deliberately left unconstrained because it also accepts a bare repository name alongside `owner`.
- Dedicated-tool enforcement for `issues/{n}/issue-field-values` and `PATCH repos/{owner}/{repo}/issues/{n}` in `check-api-tools.sh`. A write of an issue's field values routes to `issue_field_set` under `block_api_tool_write`; a `GET` of the same path routes to `issue_view` with `with_field_values`, under `block_api_tool_read`.

### Changed
- `shared/mcpserver_core.sh` is now vendored from [shopwareLabs/bash-mcp-sdk](https://github.com/shopwareLabs/bash-mcp-sdk) `v2.0.0` instead of being maintained in this repository. The file is byte-identical to `lib/mcpserver_core.sh` at that tag; `.mcp-sdk.lock` records the release and `renovate.json` opens a PR when a new one is published. Protocol changes now go to the SDK repository and arrive here as a lock bump — a local edit is overwritten by the next update.
- Tool-call argument validation now enforces a declared `type`, a declared `pattern` on string values, `items.type` / `items.enum` on every element of an array, and `enum`. The `required` and `additionalProperties` checks were already applied. Diagnostics report the most fundamental defect first, in the order missing, unknown, type, pattern, items, enum. **Breaking for callers:** an argument of the wrong single type that was previously accepted and passed through to `gh` now returns an `isError` result naming the parameter, its expected type and the value received. This affects the integer-typed paging and output parameters — `limit`, `max_lines`, `tail_lines`, `grep_context_before`, `grep_context_after`, `line_start`, `line_end` — where a quoted number such as `"20"` is now refused. A `type` declared as a list of alternatives is enforced the same way: identifier parameters declare `["integer", "string"]` and accept `339` and `"339"` alike, while a value of neither type is refused naming both — `number expected integer or string, got boolean`.
- `project_view.number`, and `issue_number` / `sub_issue_number` on `sub_issue_add` and `sub_issue_remove`, now declare `["integer", "string"]`. They were the only numeric identifiers still declared integer-only, so the string form a client may send would have been refused by the stricter validation above. The tool functions read both forms through `jq -r`; `sub_issue_add` and `sub_issue_remove` check the result with `_gh_validate_number`, while `project_view` checks that it is non-empty. Only the schemas were narrower.

### Fixed
- Argument validation no longer skips every check when `arguments` is present but is not a JSON object. A `null` or `false` value made the validator's jq pipeline fail, the failure was masked by a trailing `|| true`, and the call was dispatched with `required` and `additionalProperties` unenforced. A non-object is now rejected by name and type, and a validator that cannot evaluate its input reports that instead of returning success.
- `pr_comments.paginate` and `run_logs.failed_only` now honor a boolean `false`. jq had treated `false` as an absent value and selected the `true` default, so both options could not be disabled.

### Removed
- `plugin-tests/mcp-shared/mcp_argument_validation.bats` and `plugin-tests/github-mcp/extra_log_file.bats`. Both covered functions that belong to the vendored SDK (`validate_tool_arguments`, `handle_tools_call`, `log`, `_configure_extra_log_file`), which tests them in its own suite. `plugin-tests/github-mcp/tool_schemas.bats` replaces them with what only this repository can check: that the shipped tool schemas describe the calls clients make.

## [3.5.0] - 2026-07-13

### Added
- Codex plugin support through `.agents/plugins/marketplace.json` and `.codex-plugin/plugin.json`. The Codex manifest registers the existing `gh-tooling` and `gh-tooling-write` servers inline and launches the shared server scripts without replacing the active project working directory.
- Codex coverage for hook tool namespaces, project `cwd` handling, and `.codex/` configuration discovery.

### Changed
- The shared hooks now recognize both Claude Code and Codex input/tool-name formats. Block messages recommend the namespace used by the active host.
- `.codex/.mcp-gh-tooling.json` is now a supported host-specific override. When `.claude/` and `.codex/` configs both exist, the active host's config has the highest priority.
- `enforce_mcp_tools: false` now disables dedicated API-tool enforcement as documented, in addition to disabling Bash-command enforcement.

## [3.4.0] - 2026-06-25

### Added
- Tool-call arguments are now validated server-side against the called tool's declared `inputSchema` before dispatch, on both the read and write servers. Every `required` field must be present, and when the schema sets `additionalProperties: false` any field outside `properties` is rejected — returned as an `isError` result naming the offending parameters. This adds `required`-field enforcement and moves unknown-field rejection into the server itself, complementing the MCP-layer `additionalProperties: false` checks added in 3.1.0. Tools without a schema are left unvalidated. Added as `validate_tool_arguments` in the shared `mcpserver_core.sh`.

## [3.3.0] - 2026-06-25

### Changed
- `pr_view` now requires the PR `number`. The input schema marks `number` as `required`, and `pr.sh` rejects a missing number with `"Error: number is required for pr_view"`. Previously `number` was optional: when omitted, the tool resolved the current branch's PR via `gh pr list --head <branch>`. **Migration:** callers that omitted `number` to view the current branch's PR must now resolve and pass the PR number explicitly.

### Removed
- Current-branch PR fallback in `pr_view`. The `gh pr list --head <branch>` resolution path was removed. It silently resolved a *different* PR when the number was passed under a wrong key (for example `pr` instead of `number`), returning the wrong PR instead of failing — the failure mode this change eliminates. The tool description (`tools-read.json`) and `REFERENCE.md` were updated to state that `number` is required, and the bats suite now passes an explicit number.

## [3.2.0] - 2026-05-28

### Added
- `release_list` read tool for looking up release versions across one or more repositories. Built for dependency-update tasks: pass a `repos` array to get the latest version of each in a single call, replacing the repetitive one-`api_read`-per-repo pattern against `repos/{owner}/{repo}/releases/latest`. Goes beyond "latest" with `constraint` (major `4`/`v4` or major.minor `4.2`/`v4.2` pinning), `include_prereleases`, `include_drafts`, `latest: false` to list multiple releases, `limit`, and `resolve_sha` (resolves each tag to its commit SHA for pinning GitHub Actions). Releases are re-sorted by semantic version descending in jq (GitHub returns them by publish date), so the highest version is treated as latest. `fields` projects each result to only the requested keys (e.g. `["tag_name"]` for just version numbers) and unknown field names are rejected; `jq_filter` shapes the final array (e.g. `.[].tag_name` for bare version strings).
- `check-gh-tools.sh` now blocks `gh release list` / `gh release view` (always) and `gh api repos/.../releases*` (when `block_api_commands` is enabled), redirecting to `release_list`.

## [3.1.0] - 2026-05-26

### Added
- Unified repository contract on issue and PR tools. `issue_view`, `issue_list`, `pr_view`, `pr_diff`, `pr_list`, `pr_checks`, `pr_comments`, `pr_reviews`, `pr_files`, `pr_commits` now accept `owner`+`repo` (split form) and `repository` (owner/repo string) in addition to the legacy `repo` field. This matches the shape already available on `repo_file` / `repo_tree` / `search_code`, eliminating the cross-tool param-shape inconsistency that was the structural cause of recent misuse cascades.
- Git-context-aware repo requirement on `issue_view`, `issue_list`, `pr_view`, `pr_diff`, `pr_list`, `pr_checks`. Outside a git repository, missing-repo calls now fail with `"Error: repo is required outside a git repository..."` instead of letting `gh`'s confusing `"fatal: not a git repository"` surface. Inside a git repository, omitting `repo` still falls through to `gh`'s local resolution (no regression).
- Strict schema validation across every read-tool input schema (`"additionalProperties": false`). Unknown fields (typos, fabricated parameters transferred from adjacent tools) are rejected at the MCP layer instead of being silently dropped — which previously made wrong-input cascades hard to diagnose.
- Centralized "Repository selection" reference section in `REFERENCE.md` documenting the four accepted shapes (`repo`, `repository`, `owner`+`repo`, `url`).

### Changed
- Search-family tools (`search`, `search_code`, `search_repos`, `search_commits`, `search_discussions`) renamed the search-term parameter from `query` to `search`. Aligns all search-bearing tools on one canonical name; `search` already matched `gh`'s underlying `--search` flag in `issue_list` and `pr_list`. LLM consumers pick up the renamed schema at session start.
- `jq_filter` descriptions across all schemas reworded from "Most useful when 'fields' is also set for JSON output" to "Useful for shaping JSON responses or reducing response size before the token cap" — surfaces payload-size control as a primary use case rather than a side effect of JSON shaping.
- Block messages in `check-gh-tools.sh` for `gh pr view/diff/list/checks` and `gh issue view/list` now list `repo` (or `repository`/`owner`+`repo`) among the suggested parameters. Block messages for `gh search code/repos/commits` and `gh search` use `search` instead of `query` to match the renamed parameter.

## [3.0.2] - 2026-04-19

### Changed
- Internal shellcheck cleanup in `shared/mcpserver_core.sh`. No behavior change. The `log()` function now splits `local line` from its assignment so the `local` builtin no longer masks `date`'s exit status (SC2155).

## [3.0.1] - 2026-04-18

### Changed
- `setting-up` skill aligned with the shared template by adding an optional Phase 4 (Plugin Scope Setup) and renumbering the remaining phases. The phase is a no-op for gh-tooling since its `SETUP.md` has no `## Plugin Scope Setup` section.

## [3.0.0] - 2026-04-15

### Changed (BREAKING)
- Review tool surface rewritten to match GitHub's actual review workflow:
  - **Removed** `pr_review` and `pr_review_comment`.
  - **Added** `pr_review_submit` — submits a review with optional inline code comments in a single call. Without `comments` it behaves like the old `pr_review` (event-only submit). With `comments[]` it posts to `POST /pulls/N/reviews` with a JSON body; `commit_id` is auto-fetched from the PR head if not supplied. Supports ```suggestion blocks for one-click suggested changes.
  - **Added** `pr_review_reply` — posts a threaded reply to an existing review comment via `POST /pulls/N/comments/{id}/replies`.
- `pr_review_comment` was broken: it posted to `/pulls/N/comments` without the required `commit_id` field, so every call failed. Rather than patch a tool that could not express the batched review flow, the review surface was redesigned around `pr_review_submit`.

### Fixed
- `check-api-tools.sh` read-endpoint mapping now only fires for `GET` requests. `POST /pulls/N/reviews` previously matched the read `pr_reviews` rule before reaching the write section.

## [2.1.0] - 2026-04-13

### Added
- **Permission configuration in `setting-up` skill** — new Phase 4 pre-approves gh-tooling MCP tools in `.claude/settings.local.json`. Seven permission groups bundle related tools (read, PR writes, reviews, issue writes, metadata, project writes, raw API); write groups default to `ask` and are skipped unless the write server is enabled. Merges non-destructively into any existing settings.

## [2.0.1] - 2026-04-13

### Fixed
- `setting-up` SKILL.md: bare-path reference to `references/plugin-setup.md` so progressive disclosure loads it correctly.

## [2.0.0] - 2026-04-11

### Added
- Write MCP server (`gh-tooling-write`) with 23 write tools gated by `enable_write_server` config flag
- PR lifecycle tools: `pr_create`, `pr_edit`, `pr_ready`, `pr_merge`, `pr_close`, `pr_reopen`
- Review tools: `pr_review`, `pr_comment`, `pr_review_comment`
- Issue tools: `issue_create`, `issue_edit`, `issue_close`, `issue_reopen`, `issue_comment`
- Label tools: `label_add`, `label_remove` (write), `label_list` (read)
- Assignee tools: `assignee_add`, `assignee_remove`
- Sub-issue tools: `sub_issue_add`, `sub_issue_remove` (GraphQL)
- Project tools: `project_item_add`, `project_status_set` (name-to-ID resolution), `project_list`, `project_view` (read)
- Label semantics: `labels` config map injected into SessionStart prompt
- MCP API tool blocking hook (`check-api-tools.sh`) with `block_api_tool_read` and `block_api_tool_write` config flags
- Bash CLI blocking extended to cover write commands, label, and project commands

### Changed
- Read server `api` tool renamed to `api_read` and restricted to GET requests only
- Server files renamed: `server.sh` → `server-read.sh`, `tools.json` → `tools-read.json`, `config.json` → `config-read.json`
- SessionStart prompt assembled dynamically from template with conditional write and label sections
- `.mcp.json` registers both `gh-tooling` (read) and `gh-tooling-write` (write) servers

## [1.5.0] - 2026-04-10

### Added
- **Interactive setup skill** — `setting-up` skill walks users through plugin configuration: verifies gh CLI is installed and authenticated, checks jq availability, optionally creates `.mcp-gh-tooling.json` with a default repository, validates the MCP server connection, and reports post-setup steps. Activates when users ask about setup or when MCP tools fail due to missing auth or config.

## [1.4.0] - 2026-04-01

### Added
- **SessionStart hook** — Injects MCP tool usage directives into conversation context at the start of every session. Lists all 26 available tools by category and instructs Claude to use them instead of bash `gh` commands. Includes sequential invocation rule (the stdio server processes one request at a time). Prompt is maintained in `hooks/prompts/mcp-tool-directives.md` and output uses the JSON `additionalContext` format. Respects `enforce_mcp_tools` setting.

## [1.3.1] - 2026-03-04

### Fixed
- **`pr_diff` file filter** — Passing the `file` parameter caused `"accepts at most 1 arg(s)"` because `gh pr diff` has no native file filter. File filtering is now done via post-processing instead of passing `-- <file>` to the CLI.

## [1.3.0] - 2026-02-27

### Added
- **`run_list` filters** - Added `workflow`, `status`, `event`, `user`, `created`, and `commit` parameters to `run_list`, exposing all `gh run list` filter flags.
- **`workflow_jobs`** - New composite tool that aggregates jobs across workflow runs in a single call. Reduces N+1 tool calls (run_list + N×job_view) to one invocation. Supports filtering by job name, conclusion, and step name.

## [1.2.0] - 2026-02-27

### Added
- **`search_code`** - Search for code across GitHub repositories. Supports language, extension, filename, and match filters. Set `download_to` to save matching files locally. Rate limit: 10 requests/minute.
- **`search_repos`** - Search for repositories by query, owner, topic, language, license, or star count. Query is optional — filters alone suffice.
- **`search_commits`** - Search for commits by message text, author, date range, or hash.
- **`search_discussions`** - Search for GitHub discussions via GraphQL. Supports category, author, and state filters. Set `with_comments` to include discussion comment bodies and replies.
- **`repo_tree`** - Browse repository directory contents or get the full recursive file tree. Accepts GitHub URLs, explicit params, or default repo. Use instead of `WebFetch` on GitHub tree URLs.
- **`repo_file`** - Fetch a single file from a GitHub repository as raw text. Supports line ranges, grep filtering, and local download. Use instead of `WebFetch` on GitHub blob URLs.
- Helper functions: `_gh_parse_github_url`, `_gh_validate_path`, `_gh_download_file`, `_gh_resolve_owner_repo`
- Hook blocking for `gh search code`, `gh search repos`, `gh search commits`
- Optional API blocking for `repos/.../contents/` and `repos/.../git/trees/` endpoints

## [1.1.1] - 2026-02-26

### Fixed
- **`pr_view` without number fails when `--repo` is configured** - When no PR number is provided and a default repo is set via `.mcp-gh-tooling.json`, `gh pr view --repo` requires an explicit identifier. Now resolves the current branch's PR number via `gh pr list --head` before calling `pr view`.

## [1.1.0] - 2026-02-23

### Added
- **`log_file` configuration option** - Route MCP server logs to a project-local file (e.g., `.claude/mcp-gh-tooling.log`) for easier debugging. Relative paths resolve against the project root. The default `server.log` continues to be written; the extra file is strictly additive. Invalid paths (non-existent parent directory) emit a warning and are silently skipped.

## [1.0.0] - 2026-02-23

### Added
- Initial standalone release, extracted from `dev-tooling` v2.7.0
- **`gh-tooling` MCP server** with 19 GitHub CLI tools:
  - **PR tools**: `pr_view`, `pr_diff`, `pr_list`, `pr_checks`, `pr_comments`, `pr_reviews`, `pr_files`, `pr_commits`
  - **Issue tools**: `issue_view`, `issue_list`
  - **CI/Actions tools**: `run_view`, `run_list`, `run_logs`, `job_view`, `job_logs`, `job_annotations`
  - **Commit tools**: `commit_pulls`
  - **Search tools**: `search`
  - **API escape hatch**: `api` for raw GitHub REST API calls
- **PreToolUse hook** (`check-gh-tools.sh`) enforcing MCP tool usage over bash `gh` commands
- Optional configuration via `.mcp-gh-tooling.json` (default repo, hook enforcement toggle, API command blocking)
- Shared parameters across all tools: `suppress_errors`, `fallback`
- `jq_filter` for JSON output tools with pre-execution syntax validation
- `max_lines`, `tail_lines`, and grep parameters for log/text tools
