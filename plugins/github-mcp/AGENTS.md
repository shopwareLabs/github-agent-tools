@README.md

## Directory & File Structure

```
plugins/github-mcp/
├── README.md                           # User documentation (usage, configuration, troubleshooting)
├── REFERENCE.md                        # Full tool parameter docs and examples
├── AGENTS.md                           # LLM navigation guide (this file)
├── CHANGELOG.md                        # Version history
├── SETUP.md                            # Interactive setup procedure for Claude Code, Codex, and pi (kept byte-identical to github-mcp-extension-setup's copy)
│
├── .claude-plugin/plugin.json          # Claude Code plugin manifest
├── .codex-plugin/plugin.json           # Codex plugin manifest + inline MCP registrations
├── .mcp.json                           # Claude Code MCP registrations
│
├── pi/                                  # PI EXTENSION
│   ├── index.ts                        # Extension factory: server registration, directive, gates
│   └── gate.ts                         # runScript()/runGate(): spawns a hook script, parses its result
│
├── hooks/                              # HOOKS (MCP tool enforcement)
│   ├── hooks.json                      # Hook configuration (SessionStart + PreToolUse x3)
│   ├── prompts/
│   │   ├── mcp-tool-directives.md      # SessionStart prompt template: MCP tool listing and usage rules
│   │   ├── write-operations-enabled.md # {{WRITE_SECTION}} filler when enable_write_server is true
│   │   ├── write-operations-disabled.md # {{WRITE_SECTION}} filler when enable_write_server is false/absent
│   │   ├── label-definitions-header.md # {{LABEL_SECTION}} header, followed by one generated line per label
│   │   └── host-pi.md                  # host-<host>.md: appended after the assembled template for that host
│   └── scripts/
│       ├── session-start.sh            # SessionStart hook: assembles prompt from template + conditional sections
│       ├── check-gh-tools.sh           # Blocks common gh CLI bash commands (read + write)
│       ├── check-api-tools.sh          # Blocks MCP api_read/api tool bypass of dedicated tools
│       └── lib/
│           ├── common.sh              # Shared: resolve_hook_context(), find_mcp_config(), parse_hook_input(), load_mcp_config(), block_tool()
│           └── shell-commands.sh      # shell_commands_parse(): the simple commands a bash command line runs, for check-gh-tools.sh
│
├── shared/                             # SHARED FRAMEWORK (language-agnostic)
│   ├── mcpserver_core.sh              # JSON-RPC 2.0 protocol handler (vendored)
│   ├── config-dirs.sh                 # github_mcp_config_dirs(): host config directory order for hooks and servers
│   ├── config-file.sh                 # github_mcp_config_value(): config value reads that report a malformed config instead of falling back
│   ├── config-resolve.sh              # github_mcp_resolve_config(): shared config lookup across host and editor directories and linked worktrees
│   ├── api-tool-rules.sh              # github_mcp_api_tool_blocking(), github_mcp_api_tool_rule(), github_mcp_api_effective_method(), github_mcp_api_has_body(), github_mcp_api_graphql_query(): api_read/api endpoint and GraphQL mutation rules for check-api-tools.sh and the servers
│   └── block-message.sh               # github_mcp_block_message(), rewrite_for_codemode(): block message for hooks and servers
│
└── mcp-server-gh/                      # GITHUB CLI MCP SERVERS
    ├── server-read.sh                 # Read server entry point - loads optional .mcp-gh-tooling.json
    ├── server-write.sh                # Write server entry point - gated by enable_write_server config
    ├── config-read.json               # Read server metadata (name="gh-tooling")
    ├── config-write.json              # Write server metadata (name="gh-tooling-write")
    ├── tools-read.json                # Read tools (PR, issue, CI, commit, search, repo, release, label, project, api_read)
    ├── tools-write.json               # Write tools (PR lifecycle, reviews, issues, issue types/fields, labels, assignees, sub-issues, projects, api)
    ├── tools-empty.json               # Tools list the write server reports while enable_write_server is false
    ├── mcp-gh-tooling.schema.json     # JSON Schema for .mcp-gh-tooling.json
    └── lib/
        ├── common.sh                  # _load_gh_config(), _gh_validate_number/repo/sha(), _gh_resolve_repo(), _gh_require_issue(), _gh_capture_split(), _gh_run_split(), _gh_command_output(), _gh_validate_jq_filter(), _gh_post_process(), _gh_parse_github_url(), _gh_validate_path(), _gh_download_file(), _gh_resolve_owner_repo()
        ├── graphql.sh                 # _gh_graphql_request() (GraphQL error detection for both servers)
        ├── review_json.sh             # _gh_normalize_rest_review(), _gh_normalize_graphql_review(), _gh_normalize_rest_review_comment(), _gh_normalize_graphql_review_thread()
        ├── pr_anchors.sh               # _gh_pr_anchor_fetch(), _gh_pr_anchor_validate(), _gh_pr_anchor_parse_patch()
        ├── review_validate.sh          # tool_pr_review_validate()
        ├── review_read.sh              # tool_pr_review_view()
        ├── review_snapshot.sh          # tool_pr_review_snapshot() (PR review data by section, paginated list reads)
        ├── threads.sh                 # _gh_threads_fetch_raw(), _gh_threads_complete_comments(), tool_pr_threads()
        ├── threads_write.sh           # tool_pr_thread_set_resolved(), _gh_review_reply_pending_thread()
        ├── pr.sh                      # tool_pr_view/diff/list/checks/comments/reviews/files/commits()
        ├── pr_write.sh                # tool_pr_create/edit/ready/merge/close/reopen()
        ├── issue.sh                   # tool_issue_view(), tool_issue_list()
        ├── issue_schema.sh            # tool_issue_schema() (org issue types + issue fields, name filters)
        ├── issue_write.sh             # tool_issue_create/edit/close/reopen/comment()
        ├── issue_schema_write.sh      # tool_issue_type_set(), tool_issue_field_set() (name-to-ID resolution, PUT replace)
        ├── review_write.sh            # tool_pr_review_submit() (one-shot and pending review_id paths), tool_pr_comment(), tool_pr_review_reply(), tool_comment_edit()
        ├── review_draft.sh            # tool_pr_review_draft(), tool_pr_review_delete(), pending draft read and anchor validation helpers
        ├── run.sh                     # tool_run_view(), tool_run_list(), tool_run_logs(), tool_workflow_jobs()
        ├── job.sh                     # tool_job_view(), tool_job_logs(), tool_job_annotations()
        ├── commit.sh                  # tool_commit_pulls()
        ├── search.sh                  # tool_search(), tool_search_code(), tool_search_repos(), tool_search_commits(), tool_search_discussions()
        ├── repo.sh                    # tool_repo_tree(), tool_repo_file()
        ├── release.sh                 # tool_release_list() (batch, semver pinning, tag→SHA)
        ├── label.sh                   # tool_label_list() (read), tool_label_add(), tool_label_remove() (write)
        ├── assignee_write.sh          # tool_assignee_add(), tool_assignee_remove()
        ├── sub_issue_write.sh         # tool_sub_issue_add(), tool_sub_issue_remove() (GraphQL)
        ├── project.sh                 # tool_project_list(), tool_project_view() (read), tool_project_item_add(), tool_project_status_set() (write, project name to number; status set by name through gh)
        ├── api.sh                     # tool_api_read() (GET only), tool_api() (all methods)
        └── before_tool_call.sh        # mcp_before_tool_call(): applies shared/api-tool-rules.sh to api_read/api calls in both servers
```

## Component Overview

This plugin provides:
- **Two MCP Servers** via `.mcp.json` in Claude Code and inline `mcpServers` in
  `.codex-plugin/plugin.json` in Codex:
  - `gh-tooling` (read) - read-only GitHub tools (PRs, issues, CI, commits, search, repo, releases, labels, projects, read-only API)
  - `gh-tooling-write` (write) - write tools (PR lifecycle, reviews, issues, issue types/fields, labels, assignees, sub-issues, projects, full API). Gated by `enable_write_server` config flag.
- **SessionStart Hook** via the shared `hooks/hooks.json`:
  - Assembles MCP tool directives dynamically from template with conditional write and label sections
  - Prompt template maintained in `hooks/prompts/mcp-tool-directives.md`
  - Outputs JSON `additionalContext` format
- **PreToolUse Hooks** via `hooks/hooks.json`:
  - `check-gh-tools.sh` - Blocks bash commands that should use MCP tools instead (both read and write commands)
  - `check-api-tools.sh` - Blocks `api_read` and `api` MCP tools when targeting endpoints with dedicated tools (opt-in via `block_api_tool_read`/`block_api_tool_write`)
- All hook types configurable via `enforce_mcp_tools: false` in `.mcp-gh-tooling.json`
- **pi Extension** via `pi/index.ts` (the package entry point declared in root `package.json`'s
  `pi.extensions`), loaded only by pi:
  - Registers both MCP servers with `exposure: "codemode"`, same command scripts as Claude Code and
    Codex; the model calls the tools from scripts of pi's `codemode` tool
  - Runs `session-start.sh` on `session_start` and stores its directive for `before_agent_start`
  - Runs `check-gh-tools.sh`/`check-api-tools.sh` on `tool_call` through `pi/gate.ts`'s
    `runGate()`/`runScript()` in place of hooks.json's PreToolUse matchers

## Architecture

### Config Loading

Both MCP servers and the enforcement hooks resolve their configuration through `github_mcp_resolve_config <anchor_dir> <active_host> <config_file_name>` in `shared/config-resolve.sh`:
- It returns 0 when a config file is found, 1 when no file exists, or 2 when `MCP_GH_TOOLING_CONFIG` is set to a missing file. It writes nothing to stderr; callers keep the existing log lines and globals: `GH_TOOLING_CONFIG_FILE` on the servers and `CONFIG_FILE` in hooks. The servers call it from `_load_gh_config()` in `mcp-server-gh/lib/common.sh`; hooks call it from `find_mcp_config()` in `hooks/scripts/lib/common.sh`.
- Anchors, host selection, lookup order, and documented limitations are specified in `README.md` §Configuration Priority. Host directory order comes from `github_mcp_config_dirs()` in `shared/config-dirs.sh`.
- `PROJECT_ROOT` remains exported and is the base for relative `log_file` paths, which can differ from the config search root.
- The write server checks `enable_write_server` at startup and returns the empty tools list when disabled. Servers resolve their config file at startup; hooks resolve it on every call.

### Protocol Flow

```
Claude Code / Codex → stdin → server-read.sh → mcpserver_core.sh → tool_* function
                                                                ↓
Claude Code / Codex ← stdout ← JSON-RPC response ← formatted output

Claude Code / Codex → stdin → server-write.sh → mcpserver_core.sh → tool_* function
                                                                ↓
Claude Code / Codex ← stdout ← JSON-RPC response ← formatted output
```

### Tool Dispatch Convention

Tools in `tools-read.json` and `tools-write.json` map to bash functions with `tool_` prefix:
- Uses bash arrays (`local -a cmd=("gh" "pr" "view" "${number}")`) for injection-safe argument passing
- `_gh_resolve_repo()` falls back to `GH_DEFAULT_REPO` from config
- Write tools that would act on a pull request sharing the number call `_gh_require_issue()` before writing and refuse it; `REFERENCE.md` §Issue Number Checks lists them
- Shared parameters (`suppress_errors`, `fallback`): which tools take them is in `REFERENCE.md` §Shared Tool Parameters
- Tools with JSON output support `jq_filter` with pre-execution syntax validation
- Tools that accept `grep_pattern` validate it with `_gh_validate_grep_pattern()` before calling `gh`
- Log/text tools support `max_lines`, `tail_lines`, and grep parameters

### Standard execution block

Runs the command through `_gh_run_split __raw <read|write> <tool> "${cmd[@]}" || __exit=$?` in `lib/common.sh`, which captures stdout and stderr apart. A tool's stderr does not join a successful result: the SDK logs non-empty stderr at `WARN` and returns stdout alone. On success the result is stdout: gh prints notices on stderr even then, such as an agent hint after `gh pr view`. On success, a `write` result is stderr when stdout is empty, because `gh pr close` and similar commands print their only confirmation there. On failure the result is stdout, then stderr: `gh api` prints an HTTP error's JSON body on stdout and the reason on stderr.

On failure call `_gh_print_fallback "${args}" && return 0` before applying `suppress_errors` to the error output. `_gh_resolve_org`, `_gh_resolve_issue_type`, `_gh_resolve_issue_field_values` and `_gh_resolve_project_number` return 2 when their `gh` lookup fails, and their callers apply the fallback the same way. Status 1 from these resolvers marks a validation or not-found error and stays an error. On success a read tool passes `__raw` through `_gh_post_process()`. A command that reads a body from stdin gets it by redirect, `< <(printf '%s' "${body}")`: in a pipeline the helper runs in a subshell and can't set `__raw`.

Where gh's stdout is a value the tool parses (an ID, a SHA, a JSON listing) rather than the tool's own output, capture it with `_gh_capture_split` so a gh warning on stderr never becomes part of the value.

## Key Navigation Points

| Task | Primary File | Secondary File | Key Concepts |
|------|--------------|----------------|--------------|
| Add read tool | `mcp-server-gh/lib/<group>.sh` | `mcp-server-gh/tools-read.json` | `tool_*()`, array-based `gh` args |
| Add write tool | `mcp-server-gh/lib/<group>_write.sh` | `mcp-server-gh/tools-write.json` | `tool_*()`, array-based `gh` args |
| Edit SessionStart prompt | `hooks/prompts/mcp-tool-directives.md` | `hooks/scripts/session-start.sh` | Template + conditional sections |
| Add blocked gh command | `hooks/scripts/check-gh-tools.sh` | - | `block_tool()`, `gh_command()`, `gh_api_command()`, `gh_api_read()` |
| Change which shell syntax the gh hook parses | `hooks/scripts/lib/shell-commands.sh` | `hooks/scripts/check-gh-tools.sh` | `shell_commands_parse()`, `SHELL_CMD_WORDS`/`SHELL_CMD_START`/`SHELL_CMD_COUNT` |
| Add blocked API endpoint | `shared/api-tool-rules.sh` | - | `github_mcp_api_tool_rule()`, used by `check-api-tools.sh` and both servers |
| Modify shared hook logic | `hooks/scripts/lib/common.sh` | - | `parse_hook_input()`, `load_mcp_config()`, `block_tool()` |
| Change the host config directory order | `shared/config-dirs.sh` | - | `github_mcp_config_dirs()`, used by hooks and servers |
| Change project config lookup | `shared/config-resolve.sh` | `mcp-server-gh/lib/common.sh`, `hooks/scripts/lib/common.sh` | `github_mcp_resolve_config()`, project anchors, linked-worktree fallback |
| Modify Claude Code registration | `.mcp.json` | `.claude-plugin/plugin.json` | `${CLAUDE_PLUGIN_ROOT}` |
| Modify Codex registration | `.codex-plugin/plugin.json` | - | Inline `mcpServers`, inherited project cwd |
| Disable hook enforcement | `.mcp-gh-tooling.json` | - | `enforce_mcp_tools: false` |
| Enable write server | `.mcp-gh-tooling.json` | - | `enable_write_server: true` |
| Configure label semantics | `.mcp-gh-tooling.json` | - | `labels: {...}` map |
| Modify protocol | upstream `shopwareLabs/bash-mcp-sdk` | - | `shared/mcpserver_core.sh` is vendored; see root `AGENTS.md` |
| Update read tool schemas | `mcp-server-gh/tools-read.json` | - | JSON Schema Draft 7 |
| Update write tool schemas | `mcp-server-gh/tools-write.json` | - | JSON Schema Draft 7 |

## When to Modify What

**Adding a new read tool:**
1. Choose or create appropriate `mcp-server-gh/lib/<group>.sh` (pr, issue, run, job, commit, search, label, project)
2. Add `tool_<name>()` function using bash arrays for gh CLI args (not string eval)
3. Validate inputs via `_gh_validate_number()`, `_gh_validate_repo()`, `_gh_validate_sha()` from `lib/common.sh`; validate jq_filter via `_gh_validate_jq_filter()`
4. Use the standard execution block (`_gh_run_split` with `read`, plus suppress_errors/fallback) instead of a bare `"${cmd[@]}"`; pipe output through `_gh_post_process()` for jq/grep/head/tail support
5. Add `suppress_errors`, `fallback`, and any applicable `jq_filter`/`max_lines`/`tail_lines`/grep params to `tools-read.json` inputSchema
6. Add tool definition to `mcp-server-gh/tools-read.json`
7. If new file: source it in `mcp-server-gh/server-read.sh`
8. Update README.md and REFERENCE.md

**Adding a new write tool:**
1. Choose or create appropriate `mcp-server-gh/lib/<group>_write.sh`
2. Add `tool_<name>()` function using bash arrays for gh CLI args
3. Use the standard execution block (`_gh_run_split` with `write`, plus suppress_errors/fallback) instead of a bare `"${cmd[@]}"`
4. If the write would act on a pull request that has the same number as the issue, call `_gh_require_issue()` after the arguments are validated and before the write, and list the tool in `REFERENCE.md` §Issue Number Checks; a tool whose `type` chooses between `pr` and `issue` calls it for `issue` only. End the call with `|| { [[ $? -eq 2 ]] && return 0; return 1; }`: status 2 means the lookup failed and `fallback` answered, so the tool returns 0 without writing
5. Add tool definition to `mcp-server-gh/tools-write.json`
6. If new file: source it in `mcp-server-gh/server-write.sh`
7. Add bash command blocking in `hooks/scripts/check-gh-tools.sh` with `gh_command`, `gh_api_command` or `gh_api_read` over the parsed commands
8. Update README.md and REFERENCE.md

**Modifying the pi extension:**
1. `pi/index.ts` registers the servers, runs the SessionStart directive, and wires the two gates —
   it calls the same scripts as `hooks/hooks.json`, so a new blocked command or a directive change
   needs no change here
2. `pi/gate.ts` only spawns a script and interprets its exit code; change it only to change how a
   gate script's result is turned into a block/allow decision
3. Both files import pi's own packages with `import type` only, so the extension keeps no runtime
   dependency on them

**Key design decisions:**
- No environment wrapping (gh always runs natively on host)
- Config is optional (no config = works with no default repo)
- Uses bash arrays instead of string eval for injection safety
- Read/write separation: read server always active, write server gated by config flag
- Every host launches the same server scripts; do not fork the MCP implementation by host
- The Codex launcher locates the installed plugin but leaves `cwd` unset so the server inherits the
  active project directory used for GitHub repository inference and project config discovery
- Hook has three enforcement layers: `enforce_mcp_tools` (default `true`) blocks high-level subcommands; `block_api_commands` (default `false`, opt-in) blocks `gh api` bash calls; `block_api_tool_read`/`block_api_tool_write` (default `false`, opt-in) blocks MCP API tool bypass. The servers apply the `block_api_tool_*` endpoint rules too, through the SDK's `mcp_before_tool_call`, so a client without the hooks is covered

## Integration with Other Plugins

The raw server IDs stay `gh-tooling` and `gh-tooling-write`, but model-visible tool names depend on
the host:

| Host | Read tools | Write tools |
|------|------------|-------------|
| Claude Code | `mcp__plugin_github-mcp_gh-tooling__<tool_name>` | `mcp__plugin_github-mcp_gh-tooling-write__<tool_name>` |
| Codex | `mcp__gh_tooling__<tool_name>` | `mcp__gh_tooling_write__<tool_name>` |
| pi | `mcp__gh_tooling__<tool_name>` | `mcp__gh_tooling_write__<tool_name>` |

```yaml
# Codex read tools
tools: mcp__gh_tooling__pr_view, mcp__gh_tooling__run_logs, mcp__gh_tooling__search

# Codex write tools
tools: mcp__gh_tooling_write__pr_create, mcp__gh_tooling_write__pr_comment, mcp__gh_tooling_write__label_add
```

## Testing

BATS tests for hook scripts and MCP tool functions are in `plugin-tests/github-mcp/`; the pi extension's
own unit tests are Node tests under `plugin-tests/github-mcp/pi/`:

| Test File | Coverage |
|-----------|----------|
| `api_read_restriction.bats` | `api_read`'s GET-only method allow-list versus `api`'s full method access |
| `api_tool_server_enforcement.bats` | `block_api_tool_read`/`block_api_tool_write` enforced by the servers on a `tools/call`, with no host hook, including GraphQL mutations |
| `check_api_tools.bats` | Dedicated API-tool enforcement for the Claude Code tool namespace and the sanitized one Codex and pi share, for REST endpoints and GraphQL mutations |
| `config_entry_points.bats` | Shared config resolution wiring through both MCP servers and the SessionStart and PreToolUse hooks: per-host anchor selection including the real Codex `PLUGIN_ROOT` hook environment with a stale `CLAUDE_PROJECT_DIR`, server anchor precedence, override pass-through including missing overrides, relative `log_file` base, one linked-worktree inherited config with write tools and the enabled SessionStart section, write-disabled config, and malformed-config fail-closed behavior |
| `config_resolver.bats` | `github_mcp_resolve_config` on throwaway git fixtures: standard and relative-pointer linked worktrees including paths with spaces, worktree subdirectory anchors, main-checkout bounds, host/editor/root priority, symlinked, trailing-slash, and case-differing anchors, bare-first-record rejection and stop-at-first-record, non-standard worktree layouts with decoys, override handling, git failure, and inherited git environment variables |
| `download_cancel_cleanup.bats` | Partial-file cleanup when a `repo_file` or `search_code` download is cancelled mid-write |
| `gh_stderr_results.bats` | How read and write tools build their result from gh's stdout and stderr on success and failure |
| `gh_tools.bats` | GitHub CLI read-command blocking (gh pr, gh issue, gh run, gh search, gh api), including quoted command words, substitutions, control structures, separators and redirections. Also covers literal `gh` text that isn't a command, plus host and config resolution, including `GITHUB_MCP_HOST` taking precedence over a stale `CLAUDE_PROJECT_DIR` in hooks |
| `gh_tools_write.bats` | GitHub CLI blocking for the write-server commands (gh pr/issue create/edit/close/reopen/review/comment, gh project item-add/item-edit) and for `gh label list` and `gh project list`/`view`/`field-list` |
| `mcp_tool_gh.bats` | MCP tool shared parameters (`_gh_validate_jq_filter`, `_gh_post_process`, `suppress_errors`, `fallback`) and core read tool behavior (`pr_view`/`diff`/`list`/`checks`/`comments`/`reviews`/`files`/`commits`, `issue_view`/`list`, `run_view`/`list`/`logs`, `workflow_jobs`, `commit_pulls`, `search`/`search_code`/`search_repos`/`search_commits`/`search_discussions`, `repo_tree`/`repo_file`, `job_view`/`logs`/`annotations`) |
| `read_tools_escape_sequences.bats` | ANSI escape-sequence stripping and byte-for-byte downloads across `job_logs`, `api`, `repo_file` |
| `read_tools_issue_schema.bats` | `issue_schema` org resolution, name filters, and merge output |
| `read_tools_issue_view_fields.bats` | `issue_view`'s `with_field_values` REST merge, single-select option-name resolution, and validation |
| `read_tools_jq_filter_fields.bats` | `jq_filter`/`fields` interaction across the pr, run, issue, and search read tools |
| `read_tools_new.bats` | `label_list`, `project_list`, and `project_view` filtering; `project_list` past gh's default limit; `project_view` field merge and field-list limit |
| `release_tools.bats` | `release_list` semver ranking, prereleases, major/minor constraints, batch mode, `fields`, and `resolve_sha` |
| `server_startup_tools_list.bats` | `server-read.sh` startup validation of `tools-read.json` |
| `session_start.bats` | Shared SessionStart context and host-specific config discovery |
| `session_start_write.bats` | SessionStart write-section and label-section rendering |
| `tool_dispatch_declaration.bats` | Read and write server dispatch limited to the tools each declares |
| `tool_schemas.bats` | Shipped tool schemas against the vendored validator: identifier unions, required fields, defaults, and validation round-trips |
| `write_server_gating.bats` | Write-server gating and active-host config priority |
| `write_tools_api.bats` | `api`'s `body`: the `--input -` arguments, the stdin payload for object and string bodies and a GraphQL mutation, the POST default when `method` is omitted, and an explicit GET with a body |
| `write_tools_edit_params.bats` | `label_add`/`label_remove` and `assignee_add`/`assignee_remove` routing through `gh pr edit`/`gh issue edit`, and for `type: "issue"` the pull request refusal and a failed lookup |
| `write_tools_graphql.bats` | `sub_issue_add`/`sub_issue_remove` GraphQL mutations and node-ID resolution |
| `write_tools_issue.bats` | `issue_create`/`edit`/`close`/`reopen`/`comment` parameter handling, and for `issue_edit`/`close`/`reopen`/`comment` the pull request refusal and a failed lookup |
| `write_tools_issue_schema.bats` | `issue_type_set` and `issue_field_set` name resolution and value checks, the pull request refusal, and a failed lookup |
| `write_tools_pr.bats` | `pr_create`/`edit`/`ready`/`merge`/`close`/`reopen` parameter handling |
| `write_tools_project.bats` | `project_item_add` and `project_status_set` project name resolution, including projects past gh's default limit of 30; the `gh project item-edit` arguments `project_status_set` passes; for both tools the pull request refusal and a failed lookup |
| `write_tools_review.bats` | `pr_review_submit`/`pr_comment`/`pr_review_reply`/`comment_edit` parameter handling and REST payloads, including `pr_review_submit` anchor validation and `comment_edit`'s URL forms and rejections |
| `review_common.bats` | REST and GraphQL review/thread JSON normalizers: anchors, ids as strings, single-line `startLine` quirk, outdated threads, false state, and the shared review shape |
| `review_validate.bats` | Anchor validation helper and `pr_review_validate`: file patch parsing, range checks, missing/unparsable patches, files pagination and cap, tool fetch errors, and files pages or accumulated results larger than the argument size limit |
| `review_read.bats` | `pr_review_view` pending GraphQL read with `PENDING` comment filtering, submitted REST read with paginated PR-wide comments, PR-scoped lookup failures, the comment pagination cap, and pending reviews, pending comments, or submitted comment pages larger than the argument size limit |
| `review_snapshot.bats` | `pr_review_snapshot` section selection and normalization, argument and repository validation, page merging, the commit and files limits, `fallback`/`suppress_errors` against malformed responses and GraphQL errors, and dispatch through the read server |
| `review_draft.bats` | `pr_review_draft` creation and update lifecycle, the draft state table, ownership and input preflights, mid-way and verification failures, `pr_review_delete`, the pending-review `review_id` path of `pr_review_submit`, and draft updates with comments larger than the argument size limit |
| `thread_tools.bats` | `pr_threads` pagination/normalization/caps including a thread larger than the argument size limit, `pr_thread_set_resolved` response checks, and `pr_review_reply` pending-thread preflight and GraphQL path |
| `pi/gate.test.ts` | `runGate()`/`runScript()`: exit codes, stderr capture, stdin handling, and the timeout that kills a gate's background children |
| `pi/index.test.ts` | The extension's event handlers on a fake pi: the `github_mcp` section from session-start output (malformed output and non-zero exits add none), and which `bash` and `api_read` calls the gates block or let through |

The vendored SDK's own surface — argument validation and logging — is tested upstream in
`shopwareLabs/bash-mcp-sdk`, not here.

Run tests: see root `AGENTS.md` §BATS and §Node and pi for the exact commands, and the one-time BATS
setup.

## External References

- [Bash MCP SDK](https://github.com/shopwareLabs/bash-mcp-sdk) - source of the vendored `shared/mcpserver_core.sh`; pinned in `.mcp-sdk.lock`
- [MCP Protocol Specification](https://modelcontextprotocol.io/specification) - JSON-RPC 2.0 protocol details
