# github-mcp

> **Experimental Community Project**: Maintained by Shopware Labs, not an official Shopware product. Not affiliated with, endorsed by, or sponsored by GitHub, Anthropic, OpenAI, or any other platform or AI provider. Provider and product names are used only to describe compatibility. Provided as-is without warranty.

GitHub CLI tools via MCP (Model Context Protocol). Wraps the `gh` CLI for pull requests, issues, CI runs, jobs, commits, search, labels, projects, and repository file browsing. Two MCP servers: a read server (always active) and a write server (opt-in). Configuration-optional: works without a config file when `gh` is authenticated.

## Features

### Read Server (gh-tooling)
- **PR inspection** via `pr_view`, `pr_diff`, `pr_list`, `pr_checks`
- **PR review data** via `pr_comments`, `pr_reviews`, `pr_review_view`, `pr_files`, `pr_commits`, `pr_review_validate`, `pr_threads`, `pr_review_snapshot`
- **Issue operations** via `issue_view`, `issue_list`, `issue_schema`
- **GitHub Actions CI** via `run_view`, `run_list`, `run_logs`, `workflow_jobs`
- **Job-level CI debugging** via `job_view`, `job_logs`, `job_annotations`
- **Commit PR lookup** via `commit_pulls`
- **Cross-repo search** via `search` (issues and PRs), `search_code`, `search_repos`, `search_commits`, `search_discussions`
- **Repository browsing** via `repo_tree` (directory listings) and `repo_file` (file content) -- use instead of WebFetch on GitHub URLs
- **Release lookup** via `release_list` -- batch latest-version lookup across repos, semver pinning, prerelease handling, tag-to-SHA resolution
- **Labels** via `label_list`
- **Projects** via `project_list`, `project_view`
- **Read-only API access** via `api_read` (GET only)

### Write Server (gh-tooling-write)
- **PR lifecycle** via `pr_create`, `pr_edit`, `pr_ready`, `pr_merge`, `pr_close`, `pr_reopen`
- **Reviews** via `pr_review_submit`, `pr_review_draft`, `pr_review_delete`, `pr_comment`, `pr_review_reply`, `pr_thread_set_resolved`, `comment_edit` (edits an issue or PR conversation comment, an inline review comment, or a review summary by its URL)
- **Issue lifecycle** via `issue_create`, `issue_edit`, `issue_close`, `issue_reopen`, `issue_comment`
- **Labels** via `label_add`, `label_remove`
- **Assignees** via `assignee_add`, `assignee_remove`
- **Sub-issues** via `sub_issue_add`, `sub_issue_remove` (GraphQL)
- **Projects** via `project_item_add`, `project_status_set` (projects and statuses by name)
- **Full API access** via `api` (all HTTP methods, JSON request bodies, GraphQL)

## Quick Start

### Claude Code

```bash
/plugin marketplace add shopwareLabs/github-agent-tools
/plugin install github-mcp@github-agent-tools
```

Restart Claude Code after installation for the MCP servers to initialize.

### Codex

```bash
codex plugin marketplace add shopwareLabs/github-agent-tools
codex plugin add github-mcp@github-agent-tools
```

Start a new Codex task after installation. Open `/hooks` to review and trust the bundled hooks; Codex skips plugin hooks until they are trusted.

### pi

See the root [README](../../README.md#pi) for the install commands. A new pi session or `/reload`
loads the package.

### Interactive Setup

The optional `github-mcp-extension-setup` plugin provides the `setting-up-github-mcp-extension`
skill on Claude Code, Codex, and pi. It verifies prerequisites (`gh`, `jq`), optionally creates
`.mcp-gh-tooling.json` with a default repository, pre-approves MCP tool permissions on Claude Code,
and validates the result.

#### Claude Code

```bash
/plugin install github-mcp-extension-setup@github-agent-tools
```

Ask Claude to help you set up github-mcp:

```
Help me set up github-mcp
```

#### Codex

```bash
codex plugin add github-mcp-extension-setup@github-agent-tools
```

Start a new Codex task and ask Codex to *"set up github-mcp"*.

#### pi

The root package ships the skill. From the project root, run:

```
/skill:setting-up-github-mcp-extension
```

### Verification

After restarting Claude Code or starting a new Codex task, verify the MCP servers with `/mcp`.

You should see `gh-tooling` listed as a connected server. `gh-tooling-write` is also registered, but exposes no tools until explicitly enabled.

## Configuration

### `.mcp-gh-tooling.json`

The gh-tooling server is **configuration-optional** - it works without any config file as long as `gh` is authenticated. A config file adds a default repository so you don't need to pass `repo` to every tool call.

```json
{
  "repo": "shopware/shopware"
}
```

With write server enabled and full enforcement:

```json
{
  "repo": "shopware/shopware",
  "enable_write_server": true,
  "enforce_mcp_tools": true,
  "block_api_commands": true,
  "block_api_tool_read": true,
  "block_api_tool_write": true
}
```

With label semantics:

```json
{
  "repo": "shopware/shopware",
  "enable_write_server": true,
  "labels": {
    "bug": "Confirmed bug in existing functionality",
    "enhancement": "New feature or improvement request",
    "needs-triage": "Issue requires team review and classification"
  }
}
```

With enforcement disabled:

```json
{
  "repo": "shopware/shopware",
  "enforce_mcp_tools": false
}
```

### Configuration Options

| Field                  | Type    | Default | Description                                                                                                                                                                                                                                                                                                                                              |
|------------------------|---------|---------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `repo`                 | string  | --      | Default repository in `owner/repo` format. Used when `repo` is not passed to a tool call, and for `search_code` and `search_commits` only when `owner` is not passed either.                                                                                                                                                                             |
| `enforce_mcp_tools`    | boolean | `true`  | Blocks high-level `gh` subcommands (`gh pr view`, `gh issue view`, `gh run view`, `gh search`, `gh pr create`, `gh label list`, `gh project view`, etc.) and redirects to MCP tools. Set to `false` to disable all gh hook enforcement.                                                                                                                  |
| `block_api_commands`   | boolean | `false` | When `true` (and `enforce_mcp_tools` is also `true`), additionally blocks `gh api` calls for endpoints that have a dedicated MCP tool: comment and review edits (`PATCH issues/comments/ID`, `PATCH pulls/comments/ID`, `PUT pulls/N/reviews/ID`), `pulls/N/comments`, `pulls/N/reviews`, `pulls/N/reviews/ID`, `pulls/N/reviews/ID/comments`, `pulls/N/files`, `pulls/N/commits`, `issues/N/comments`, `actions/jobs/N/logs`, `actions/jobs/N`, `check-runs/N/annotations`, `commits/SHA`, `releases`. Other `gh api` calls remain unblocked. |
| `enable_write_server`  | boolean | `false` | When `true`, the write MCP server exposes write tools (PR creation, issue editing, reviews, etc.). When `false` (default), the write server returns an empty tools list.                                                                                                                                                                                 |
| `block_api_tool_read`  | boolean | `false` | When `true`, the read server's `api_read` tool blocks requests to endpoints that have a dedicated read MCP tool, suggesting the dedicated tool instead.                                                                                                                                                                                                  |
| `block_api_tool_write` | boolean | `false` | When `true`, the write server's `api` tool blocks requests to endpoints that have a dedicated write MCP tool and GraphQL mutations whose root field has one, suggesting the dedicated tool instead.                                                                                                                                                        |
| `labels`               | object  | --      | Label name to description mapping. Injected into the SessionStart prompt so the model understands label semantics when adding, removing, or suggesting labels.                                                                                                                                                                                           |
| `log_file`             | string  | --      | Additional log file path. Relative paths resolve against `PROJECT_ROOT`: an explicit `PROJECT_ROOT`, otherwise the server's startup working directory. `CLAUDE_PROJECT_DIR` does not change this base, which can differ from the config search root.                                                                                                                                                                                                                                                                                                       |

### Configuration Priority

Both MCP servers and the enforcement hooks resolve one configuration file with the same priority order. The server project anchor is an explicit `PROJECT_ROOT` when present in the server environment (the Codex manifest forwards only `CODEX_HOME` and `MCP_GH_TOOLING_CONFIG`), else a non-empty `CLAUDE_PROJECT_DIR` unless `GITHUB_MCP_HOST` is `pi` or `codex`, else the startup working directory. Hooks select their host in this order: `GITHUB_MCP_HOST` of `pi` or `codex` names it, otherwise a non-empty `PLUGIN_ROOT` in the Codex hook environment selects Codex, otherwise a non-empty `CLAUDE_PROJECT_DIR` selects Claude Code, otherwise Codex is the fallback. Claude Code hooks anchor on `CLAUDE_PROJECT_DIR`; Codex and pi hooks anchor on the payload `cwd`. Hooks never read `PROJECT_ROOT`.

Resolution resolves the anchor to its git worktree root with `git -C <anchor> rev-parse --show-toplevel`; when git fails or is unavailable, it searches the anchor as-is with no fallback. Both servers and hooks apply these rules in order, and the first existing file wins:

1. Environment variable: non-empty `MCP_GH_TOOLING_CONFIG` wins outright. An absolute path is used as written; a relative path resolves against the project anchor. A missing file means no configuration and no discovery fallback: servers log a warning and hooks write it to stderr and use defaults. The pi extension surfaces hook stderr only in a block reason, so session-start and allowed calls do not show the warning. An empty value counts as unset.
2. Config file discovery (first existing file wins):
   - Active host directory, then the remaining host directories in the fixed order `.claude/`, `.codex/`, `.pi/`: `.claude/.mcp-gh-tooling.json`, `.codex/.mcp-gh-tooling.json`, and `.pi/.mcp-gh-tooling.json`. Servers take the active host from `GITHUB_MCP_HOST` (`pi` or `codex`; any other value or none uses the Claude Code order).
   - Editor directories in priority order: `.zed/.mcp-gh-tooling.json` (Zed), `.windsurf/.mcp-gh-tooling.json` (Windsurf/Codeium), `.kiro/.mcp-gh-tooling.json` (Kiro), `.cursor/.mcp-gh-tooling.json` (Cursor AI), `.cline/.mcp-gh-tooling.json` (Cline), `.amazonq/.mcp-gh-tooling.json` (Amazon Q Developer), and `.aiassistant/.mcp-gh-tooling.json` (JetBrains AI Assistant).
   - Project root: `.mcp-gh-tooling.json`.
3. Linked worktree fallback: when the resolved root has a regular `.git` file and no file was found there, read only the first record from `git -C <root> worktree list --porcelain`. Use that record's `worktree` path as the main checkout root only when the record is not `bare` and that path has a `.git` entry, then repeat the same search there. Later records are never read.

A file wins before JSON parsing, so a malformed local file is selected and fails closed with an error naming the file. A valid config with `enable_write_server: false` is selected and leaves the write server's tool list empty instead of failing. Discovery starts at the git worktree root, so a server launched in `packages/foo` will not read `packages/foo/.mcp-gh-tooling.json` unless `MCP_GH_TOOLING_CONFIG` selects it. One file wins, and worktree and main-checkout results never merge.

Any searched location in a worktree with a local file wins over every main-checkout location, including a lower-priority editor or root location in the worktree beating a higher-priority host location in the main checkout. This precedence follows the selected anchor: a Claude Code session started in the main checkout keeps `CLAUDE_PROJECT_DIR` as its anchor after `EnterWorktree`, so it keeps resolving against the main checkout.

Documented limitations:

- Paths containing newlines are unsupported.
- Hand-edited, copied, or forged `.git` files and worktree metadata are trusted as Git reports them; the resolver does not validate them separately.
- Linked worktrees whose first porcelain record is `bare` or names a git directory without a `.git` entry get no inheritance. This covers bare repositories, modern submodules, and `--separate-git-dir` checkouts except one whose git directory is itself named `.git`, which Git reports like a main checkout and does inherit. Local config still works; use `MCP_GH_TOOLING_CONFIG` to select the main checkout's file explicitly.
- A searched directory that cannot be traversed is treated as absent; discovery continues to the next location or the main checkout.
- `core.worktree` redirection is not modeled. The fallback uses the path Git reports as the first worktree entry; use `MCP_GH_TOOLING_CONFIG` when the redirected working tree must be selected.
- When git fails (for example due to `safe.directory`) or is unavailable, discovery searches the anchor as-is.
- Discovery from a main checkout does not search ancestors or other worktrees. A directory inside an enclosing Git repository that is not its own repository is searched at the enclosing repository's root.

Servers select their config file at startup, then read `repo`, `log_file`, and `enable_write_server` from it. Restart Claude Code, start a new Codex task, or start a new pi session or run `/reload` after changing which config file is selected or changing any startup-read value (`repo`, `log_file`, `enable_write_server`). Hooks resolve config on every call.

**Prerequisites:**
- `gh` CLI installed: `brew install gh` (macOS) or see [GitHub CLI installation](https://cli.github.com/)
- Authenticated: `gh auth login`

## Tools Reference

35 read tools + 29 write tools organized by category. See [REFERENCE.md](./REFERENCE.md) for full parameter docs and examples, including [shared failure-handling parameters](./REFERENCE.md#shared-tool-parameters).

### Read Server (gh-tooling) -- 35 tools

| Category       | Tools                                                                           |
|----------------|---------------------------------------------------------------------------------|
| PR inspection  | `pr_view`, `pr_diff`, `pr_list`, `pr_checks`                                    |
| PR review data | `pr_comments`, `pr_reviews`, `pr_review_view`, `pr_files`, `pr_commits`, `pr_review_validate`, `pr_threads`, `pr_review_snapshot` |
| Issues         | `issue_view`, `issue_list`, `issue_schema`                                      |
| CI runs        | `run_view`, `run_list`, `run_logs`, `workflow_jobs`                             |
| CI jobs        | `job_view`, `job_logs`, `job_annotations`                                       |
| Commits        | `commit_pulls`                                                                  |
| Search         | `search`, `search_code`, `search_repos`, `search_commits`, `search_discussions` |
| Repository     | `repo_tree`, `repo_file`                                                        |
| Releases       | `release_list`                                                                  |
| Labels         | `label_list`                                                                    |
| Projects       | `project_list`, `project_view`                                                  |
| Raw API        | `api_read` (GET only)                                                           |

### Write Server (gh-tooling-write) -- 29 tools

| Category     | Tools                                                                        |
|--------------|------------------------------------------------------------------------------|
| PR lifecycle | `pr_create`, `pr_edit`, `pr_ready`, `pr_merge`, `pr_close`, `pr_reopen`      |
| Reviews      | `pr_review_submit`, `pr_review_draft`, `pr_review_delete`, `pr_comment`, `pr_review_reply`, `pr_thread_set_resolved`, `comment_edit` |
| Issues       | `issue_create`, `issue_edit`, `issue_close`, `issue_reopen`, `issue_comment` |
| Issue schema | `issue_type_set`, `issue_field_set`                                          |
| Labels       | `label_add`, `label_remove`                                                  |
| Assignees    | `assignee_add`, `assignee_remove`                                            |
| Sub-issues   | `sub_issue_add`, `sub_issue_remove`                                          |
| Projects     | `project_item_add`, `project_status_set`                                     |
| Raw API      | `api` (all HTTP methods, JSON request bodies, GraphQL)                       |

## Write Server

The write server is **disabled by default**. To enable it, set `enable_write_server` to `true` in your config:

```json
{
  "enable_write_server": true
}
```

When disabled, the write server starts but returns an empty tools list, so the agent cannot discover or invoke write tools. This provides a safe default where read operations work out of the box while write operations require explicit opt-in.

After enabling, restart Claude Code, start a new Codex task, or start a new pi session or run `/reload`; the servers select their configuration at startup. `/mcp` should show tools for `gh-tooling-write` alongside `gh-tooling`.

Issue-targeted write tools refuse a pull request number instead of changing the pull request; see [REFERENCE.md](./REFERENCE.md) §Issue Number Checks for the affected tools and their behavior.

## Label Semantics

When a `labels` map is configured, the label names and descriptions are injected into the SessionStart prompt. This gives the model context about what each label means, enabling it to:

- Suggest appropriate labels when creating PRs or issues
- Understand label semantics when filtering or searching
- Apply labels correctly based on the nature of changes

```json
{
  "labels": {
    "bug": "Confirmed bug in existing functionality",
    "enhancement": "New feature or improvement request",
    "breaking-change": "Change that breaks backward compatibility",
    "needs-triage": "Issue requires team review and classification"
  }
}
```

The label descriptions appear in the session context only -- they do not modify the labels themselves in GitHub.

## MCP Tool Enforcement

This plugin enforces MCP tool usage through three layers:

### Layer 1: SessionStart Hook

Injects a directive at the start of every conversation listing all available MCP tools and instructing the agent to use them instead of bash `gh` commands. The prompt is assembled dynamically from a template, with conditional sections for write tools and label semantics. Maintained in `hooks/prompts/mcp-tool-directives.md`.

### Layer 2: Bash Command Blocking (PreToolUse)

Blocks bash commands that match known `gh` subcommands and redirects to the corresponding MCP tool. Acts as a safety net when the SessionStart directive is not followed. Covers both read and write commands.

The hook parses the command line instead of matching its text. It finds `gh` after shell separators and inside command substitutions, backticks, process substitutions, subshells, brace groups, function bodies, and loop, `if` and `case` bodies. It recognizes quoted command words such as `"gh" 'pr' view 1`.
Literal `gh` text in arguments, comments, redirection targets and heredoc bodies isn't a command. The hook still checks commands inside substitutions that Bash runs there.
`gh` started by another command, such as `env`, `xargs` or `bash -c`, is not inspected. A command line that exceeds the parser's depth or step budget is blocked instead of parsed.

### Layer 3: MCP API Tool Blocking (PreToolUse)

Optionally blocks the `api_read` and `api` tools when they target endpoints that have dedicated MCP tools, or GraphQL mutations whose root field has a dedicated write tool. Configured separately via `block_api_tool_read` and `block_api_tool_write`. Implemented in `shared/api-tool-rules.sh`, which `hooks/scripts/check-api-tools.sh` and both servers call.

The servers apply the same endpoint rules themselves, before the tool runs, so an MCP client that runs none of these hooks gets the same block message as an error result. The servers read the flags and `enforce_mcp_tools` on every call, from the config file selected at startup (see [Configuration Priority](#configuration-priority) for the lookup order); the hooks resolve it on every call with the same priority.

On pi, the extension's `tool_call` handler runs `check-gh-tools.sh` and `check-api-tools.sh` and
blocks the call when a script exits `2`. This covers calls a `codemode` script makes too: a blocked
call throws in the script with the block message.

A gate script blocks only by exiting `2`. Any other outcome — a crash, a timeout, a missing script —
lets the call past the gate, on every host. An `api_read` or `api` call that passes the gate still
goes through the servers' own endpoint check, which returns the block message as an error result.

All hook layers respect the `enforce_mcp_tools` setting and are disabled when set to `false`.

### Disabling Enforcement

To allow direct CLI invocations, set `enforce_mcp_tools` to `false` in your config:

```json
{
  "enforce_mcp_tools": false
}
```

### Blocked Commands

#### Read Commands

| Bash Command             | Dedicated Tool             |
|--------------------------|----------------------------|
| `gh pr view`             | `pr_view`                  |
| `gh pr diff`             | `pr_diff`                  |
| `gh pr list`             | `pr_list`                  |
| `gh pr checks`           | `pr_checks`                |
| `gh issue view`          | `issue_view`               |
| `gh issue list`          | `issue_list`               |
| `gh run view`            | `run_view` / `run_logs`    |
| `gh run list`            | `run_list`                 |
| `gh search code`         | `search_code`              |
| `gh search repos`        | `search_repos`             |
| `gh search commits`      | `search_commits`           |
| `gh search` (issues/prs) | `search`                   |
| `gh release list`        | `release_list`             |
| `gh release view`        | `release_list`             |
| `gh label list`          | `label_list`               |
| `gh project list`        | `project_list`             |
| `gh project view`        | `project_view`             |
| `gh project field-list`  | `project_view`             |

#### Write Commands

| Bash Command             | Dedicated Tool       |
|--------------------------|----------------------|
| `gh pr create`           | `pr_create`          |
| `gh pr edit`             | `pr_edit`            |
| `gh pr ready`            | `pr_ready`           |
| `gh pr merge`            | `pr_merge`           |
| `gh pr close`            | `pr_close`           |
| `gh pr reopen`           | `pr_reopen`          |
| `gh pr review`           | `pr_review_submit`   |
| `gh pr comment`          | `pr_comment` / `comment_edit` |
| `gh issue create`        | `issue_create`       |
| `gh issue edit`          | `issue_edit`         |
| `gh issue close`         | `issue_close`        |
| `gh issue reopen`        | `issue_reopen`       |
| `gh issue comment`       | `issue_comment` / `comment_edit` |
| `gh project item-add`    | `project_item_add`   |
| `gh project item-edit`   | `project_status_set` |

### Optional: `gh api` Bash Command Blocking

With `block_api_commands: true`, additionally blocks `gh api` bash commands that match an endpoint pattern below:

| Endpoint Pattern           | MCP Tool                  |
|----------------------------|---------------------------|
| `PATCH issues/comments/ID`, `PATCH pulls/comments/ID`, `PUT pulls/N/reviews/ID` | `comment_edit` |
| `pulls/N/comments`         | `pr_comments`             |
| `pulls/N/reviews`          | `pr_reviews`              |
| `pulls/N/reviews/ID`, `pulls/N/reviews/ID/comments` | `pr_review_view` |
| `pulls/N/files`            | `pr_files`                |
| `pulls/N/commits`          | `pr_commits`              |
| `issues/N/comments`        | `pr_review_snapshot` / `issue_view` |
| `actions/jobs/N/logs`      | `job_logs`                |
| `actions/jobs/N`           | `job_view`                |
| `check-runs/N/annotations` | `job_annotations`         |
| `commits/SHA/pulls`        | `commit_pulls`            |
| `releases`, `releases/latest`, `releases/tags/TAG` | `release_list` |
| `git/trees/...`            | `repo_tree`               |
| `contents/...`             | `repo_tree` / `repo_file` |

The read patterns match GET calls only; release assets have no dedicated tool and stay allowed.

### Optional: MCP API Tool Blocking

With `block_api_tool_read: true` and/or `block_api_tool_write: true`, the `api_read` and `api` MCP tools reject requests to endpoints that have dedicated MCP tools. This prevents the model from bypassing purpose-built tools by using the raw API tool within MCP. REST rules match the endpoint path without its query string or fragment and anchor each exact route at its end. A single review (`pulls/N/reviews/ID`) and a review's own comments (`pulls/N/reviews/ID/comments`) route to `pr_review_view`. A GET of `issues/N/comments` routes to `pr_review_snapshot` for a pull request or `issue_view` for an issue. Write routes for `POST pulls/N/reviews`, `POST pulls/N/reviews/ID/events`, and `DELETE pulls/N/reviews/ID` route to `pr_review_draft` or `pr_review_submit`, `pr_review_submit`, and `pr_review_delete`; GraphQL `addPullRequestReview`, `addPullRequestReviewThread`, and `deletePullRequestReviewComment` route to `pr_review_draft`, `submitPullRequestReview` to `pr_review_submit`, and `deletePullRequestReview` to `pr_review_delete`; `resolveReviewThread` and `unresolveReviewThread` route to `pr_thread_set_resolved`. The labels rule matches only `repos/O/R/labels`, so `search/labels` stays allowed; `git/trees/` and `contents/` still match nested paths. With `block_api_tool_write`, a call to endpoint `graphql` is also blocked when the body's `query` field contains a mutation operation whose root field has a dedicated write tool; GraphQL queries and mutations without a dedicated write tool are allowed.

### Commands NOT Blocked

- `gh auth login` (setup commands)
- `gh run download` (no dedicated MCP tool)
- `gh api` calls for endpoints without a dedicated tool (when `block_api_commands` is false)

## Integration with Other Plugins

The raw server IDs stay `gh-tooling` and `gh-tooling-write`, but each host renders model-visible tool identifiers differently:

| Host | Read tool example | Write tool example |
|---|---|---|
| Claude Code | `mcp__plugin_github-mcp_gh-tooling__pr_view` | `mcp__plugin_github-mcp_gh-tooling-write__pr_create` |
| Codex | `mcp__gh_tooling__pr_view` | `mcp__gh_tooling_write__pr_create` |
| pi | `mcp__gh_tooling__pr_view` | `mcp__gh_tooling_write__pr_create` |

Use the identifiers exposed by the active host rather than copying the other host's spelling.

## pi

### Supported versions

The oldest supported pi release is 1.5.1. CI type-checks and lints the extension against pi 1.5.1
and against the release pinned in `devDependencies`. No test runs the extension inside pi. Pi has
shipped breaking changes in 1.x minor and patch releases, so a release newer than the pinned one is
unchecked. The package declares
`@earendil-works/pi-coding-agent` as a peer dependency with the range `*`, as pi's package
documentation asks, because pi loads the extension against its own copy and does not check the range.

### Tools

- Both servers are registered with `exposure: "codemode"`: the tools are not among pi's declared
  tools. Pi declares codemode tools to the model only if `tool_search` loads them, and
  `hooks/prompts/host-pi.md` tells the model not to load them that way. A `tool_search` call aimed at
  another server's deferred tools can still load gh-tooling tools, because `tool_search` searches
  every tool with `codemode` or `deferred` exposure; pi has no exposure that keeps a tool undeclared,
  callable from `codemode`, and out of `tool_search`. The model calls the tools from scripts of pi's
  `codemode` tool, as `tools.mcp__gh_tooling__<tool>(...)` and
  `tools.mcp__gh_tooling_write__<tool>(...)`. With
  `"autoEnableCodemode": false` beside `mcpServers` in pi's MCP configuration, pi does not activate
  `codemode` automatically. Unless `codemode` or `tool_search` is active through another
  setting or server, the model cannot reach the tools and pi warns once.
- Before calling a tool for the first time, the model looks up its input schema in a
  `codemode` script with `describeTool`, using `mcp__gh_tooling__<tool>` for a read tool and
  `mcp__gh_tooling_write__<tool>` for a write tool.
- A call the server reports as failed resolves in the script to a value with `"isError":true`. A
  call pi rejects, for invalid arguments or a gate block, throws in the script.
- On the default `codemode` route the model sees only the script's output. Beyond the script's
  `max_output_tokens` (default 10,000 tokens), pi keeps the output's head and tail and tries to save
  the full output to a temporary file named in the result. The script receives each tool's complete
  result, so return only what the task needs, or use `max_lines`, `fields`, or `jq_filter`. When a
  tool is called directly (a `direct` override or a `tool_search` load), a text result over 20 KB
  reaches the model with its middle removed around a `…N chars truncated…` marker; pi tries to save
  the full text to a temporary file named in the result.
- A `gh-tooling` entry in pi's `mcp.json` (`~/.pi/agent/mcp.json` or a trusted project's
  `.pi/mcp.json`) overrides the extension's registration — this is how to change the exposure pi
  gives the server. The entry needs its own `command`, since it does not inherit the extension's,
  and must set `env: {"GITHUB_MCP_HOST": "pi"}`; without it the server uses the Claude Code config
  order and anchor while the hooks use pi's. An override that sets another exposure (`deferred` or `direct`) is
  unsupported, because `hooks/prompts/host-pi.md` and the block message direct the model to
  `codemode` calls.
- The servers need bash 5.1+ and jq 1.7+ on the `PATH` pi runs with.
- pi support covers macOS and Linux.

## Troubleshooting

### MCP Server Not Starting

1. Restart Claude Code or start a new Codex task, or start a new pi session or run `/reload`, after
   plugin installation
2. Check `/mcp` for connection status; under pi, `gh-tooling` and `gh-tooling-write` show the
   extension as their source
3. In Codex, open `/hooks` and confirm the plugin hooks are trusted if enforcement is missing
4. Verify `jq` is installed: `which jq`
5. Verify `gh` is installed and authenticated: `gh auth status`

### gh Not Authenticated

1. Run `gh auth login` and follow the prompts
2. Verify with `gh auth status`

### `jq_filter` Rejected Without `fields`

Seven read tools need `fields` before a filter has JSON to run on, and `issue_view` also accepts `with_field_values` in its place. Pass one of them alongside the filter -- see [REFERENCE.md](./REFERENCE.md) §Shared Tool Parameters.

### Write Server Not Showing Tools

1. Verify `enable_write_server` is set to `true` in the selected `.mcp-gh-tooling.json`
2. Restart the host after selecting a different config file or changing a startup-read value (see [Configuration Priority](#configuration-priority))
3. Check `/mcp` -- `gh-tooling-write` should be listed with tools

### Config File Not Discovered

1. Confirm the project anchor and selected file as described in [Configuration Priority](#configuration-priority). A config outside the searched locations, such as `packages/foo/.mcp-gh-tooling.json` in a checkout, is not read unless `MCP_GH_TOOLING_CONFIG` selects it.
2. Check `MCP_GH_TOOLING_CONFIG`: an empty value counts as unset, and a missing non-empty path yields no config with no discovery fallback (servers log a warning, hooks write it to stderr and use defaults, and pi does not show the warning on session-start or allowed calls). A relative path resolves against the project anchor. A malformed selected config fails with an error naming the file.
3. Restart the host after changing the selected file or a startup-read value, as described under [Configuration Priority](#configuration-priority); hooks resolve the config on every call.

## Dependencies

- **bash** (5.1+) — the MCP servers refuse to start below this and say so on stderr. macOS ships 3.2 as `/bin/bash` and no install replaces it, so a Mac needs a newer bash on the `PATH` the host launches the server with.
- **jq** (1.7+) — below this, tool argument validation is skipped, so the servers refuse to start rather than validate less than they claim.
- **gh** CLI (GitHub CLI, authenticated) — `project_status_set` needs 2.97.0+, the first release whose `gh project item-edit` takes `--url`, `--field`, and `--value`.
- git (optional): config discovery uses `git rev-parse` and `git worktree list` to find the worktree root and main checkout. Without git, discovery searches the anchor as-is.

## License

MIT
