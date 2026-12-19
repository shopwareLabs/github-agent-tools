## Named-value assignments

- `project.stacks` =
  - `bash` — `plugins/**/*.sh`, `.github/scripts/**/*.sh`, `plugin-tests/**/*.{bats,bash,sh}`
  - `typescript` — `plugins/github-mcp/pi/*.ts`, `plugin-tests/github-mcp/pi/*.ts`; executed directly by Node ≥22.19 type stripping, no build step (`tsconfig.json`: `erasableSyntaxOnly`, `allowImportingTsExtensions`; relative imports keep the `.ts` extension)
- `code.primitives` =
  | Call shape | Raw primitive | Helper | Invariant carried |
  |---|---|---|---|
  | Resolve the target repository from tool args | `jq` reads of `repo` / `repository` / `owner` / `url` | `_gh_resolve_owner_repo`, `_gh_resolve_owner_repo_optional` (`mcp-server-gh/lib/common.sh`) | Precedence `url` > `owner`+`repo` > `repository` > `repo` > `GH_DEFAULT_REPO`; a slash in split-form `repo` is rejected |
  | Resolve or require the repository argument | Raw `repo` argument or `GH_DEFAULT_REPO` fallback | `_gh_resolve_repo`, `_gh_require_repo`, `_gh_require_repo_or_git` (`lib/common.sh`) | Falls back to `GH_DEFAULT_REPO`; `_gh_require_repo` fails when both are empty; `_gh_require_repo_or_git` accepts a git worktree when no repository is set and fails outside git |
  | Resolve an organization | `gh repo view`, raw `org` arg | `_gh_resolve_org` (`lib/common.sh`) | Result always passes `_gh_validate_org`, so it cannot steer the request to another API path |
  | Validate a number, repo, SHA, org, or repository path argument | Ad hoc `[[ =~ ]]` checks | `_gh_validate_number`, `_gh_validate_repo`, `_gh_validate_sha`, `_gh_validate_org`, `_gh_validate_path` (`lib/common.sh`) | Number must be a positive integer; `_gh_validate_path` rejects a leading `/` and any `..` substring, including `a..b.txt` |
  | Apply caller-supplied `jq_filter` / `grep_pattern` / `head` / `tail` | Piping output through `jq` or `grep` directly | `_gh_validate_jq_filter`, `_gh_validate_grep_pattern`, `_gh_post_process` (`lib/common.sh`) | `jq_filter` compile-checked; `grep_pattern` checked against empty input; steps run in fixed `jq → grep → head → tail` order, each a no-op when unset |
  | Capture a command's stdout and stderr separately | Command substitution with a temporary file | `_gh_capture_split` (`lib/common.sh`) | Stores stdout and stderr apart through a temp file under `MCP_CALL_TMPDIR`, returns the command status, and reports a temp-file failure in the stderr variable |
  | Emit `gh` output to the model | Raw `gh` stdout | `_gh_strip_ansi` (`lib/common.sh`) | No ESC byte reaches a terminal-rendering host; BSD-`sed`-compatible BRE under `LC_ALL=C` |
  | Download file bytes to disk | `gh api … > file`, `mktemp` | `_gh_download_file` with `_gh_partial_create` / `_gh_partial_finish` / `_gh_partial_cleanup` (`lib/common.sh`) | Unique `noclobber` naming, atomic finish, partial file removed on cancellation |
  | Probe whether `gh api` supports `--allow-escape-sequences` | `gh api --help` text | `_gh_probe_allow_escape_flag` (`lib/common.sh`) | Probes once per process and sets the flag only when the help text advertises it |
  | Validate the shipped tools list before serving | Raw `jq` on `tools-read.json` / `tools-write.json` | `_gh_require_tools_list` (`lib/common.sh`) | Parses the declared tool list at startup and fails nonzero when it is unreadable or invalid |
  | Locate the project config file | Hand-listed `.claude` / `.codex` / `.pi` candidate paths | `_load_gh_config` (`mcp-server-gh/lib/common.sh`, servers), `find_mcp_config` (`hooks/scripts/lib/common.sh`, hooks), both ordered by `github_mcp_config_dirs` (`shared/config-dirs.sh`) | Both use `github_mcp_config_dirs` for host order; servers check `MCP_GH_TOOLING_CONFIG`, project root, editor directories, then host directories in reverse with the last match winning; hooks check host directories then project root with the first match winning |
  | Read a config key | `jq` on the project config file | `github_mcp_config_value` (`shared/config-file.sh`) | Returns the default only when the file or key is absent; malformed JSON or a read failure prints an error to stderr and returns nonzero |
  | Run a hook script from the pi extension | `child_process.spawn` | `runScript`, `runGate` (`plugins/github-mcp/pi/gate.ts`) | Never rejects; timeout kills the whole process group; sets `GITHUB_MCP_HOST=pi` and drops `CLAUDE_PROJECT_DIR`; blocks only on exit 2 |
  | Read the hook payload and config | Raw `cat`, `jq` on stdin and `CONFIG_FILE` | `parse_hook_input`, `resolve_hook_context`, `load_mcp_config` (`hooks/scripts/lib/common.sh`) | Payload is read from stdin; host is selected from `CLAUDE_PROJECT_DIR`, then `GITHUB_MCP_HOST`, defaulting to `codex`; empty command or `enforce_mcp_tools: false` exits 0; malformed config fails |
  | Reject a blocked Bash command or MCP `api` / `api_read` call | Ad hoc `echo … >&2; exit 2` | `block_tool <tool> <description>` (`hooks/scripts/lib/common.sh`), called by `check-gh-tools.sh` and `check-api-tools.sh` | Exit 2 is the block signal the host reads; callers pass server-qualified tool names (`mcp__gh-tooling__…` or `mcp__gh-tooling-write__…`); the message names the tool the way the active host exposes it; on pi `rewrite_for_codemode` writes each declared tool in the tool argument (bare or server-ID qualified, joined by ` or `) and each declared tool name with an underscore in the description as `tools.mcp__gh_tooling__<tool>(...)` or `tools.mcp__gh_tooling_write__<tool>(...)`, leaving single-word names such as `search` in the description unchanged; a catalog read failure leaves the names unrewritten so the function still exits 2 |
  | Invoke `gh` | A command string | `local -a cmd=(gh …)` then `"${cmd[@]}"` | Arguments stay array elements; never `eval` |
- `code.di_pattern` = TypeScript: the default export `githubMcp(pi: ExtensionAPI)` in `plugins/github-mcp/pi/index.ts` is the composition root; it computes script paths and timeouts and wires `pi.on(...)` handlers. Modules beside it (`gate.ts`) take script path, input, and timeout as parameters and hold no module-level state. Bash: a tool function `tool_<name>()` takes the JSON args string as `$1`; host and project context enter through environment variables (`GITHUB_MCP_HOST`, `CLAUDE_PROJECT_DIR`, `MCP_GH_TOOLING_CONFIG`, `GH_DEFAULT_REPO`, `PROJECT_ROOT`), with `GITHUB_MCP_HOST` set by each host's server registration or the pi extension, servers setting `PROJECT_ROOT` and `GH_DEFAULT_REPO`, and hooks deriving `HOOK_HOST` from `CLAUDE_PROJECT_DIR` then `GITHUB_MCP_HOST`; `gh` resolves from PATH, so tests substitute a `gh()` function.
- `code.export_conventions` =
  - `plugins/github-mcp/pi/index.ts` exports only the default extension factory named in root `package.json` `pi.extensions`; helpers live in sibling modules as named exports.
  - Import `@earendil-works/*` packages only with `import type`; the extension carries no runtime dependency on pi (`@typescript-eslint/no-restricted-imports` in `eslint.config.mjs` enforces this for `plugins/github-mcp/pi/**/*.ts`).
  - TypeScript files use kebab-case names, explicit module boundary types, consistent type imports and exports, and sorted imports and exports.
  - A new MCP tool is a `tool_<name>()` in `mcp-server-gh/lib/<group>.sh` plus its schema entry in `tools-read.json` or `tools-write.json`; a server runs only the tools its list declares. Source a new lib file in the server script, add the corresponding hook blocking rule, and update `README.md` and `REFERENCE.md` per `plugins/github-mcp/AGENTS.md` §When to Modify What.
- `code.footgun_additions` =
  - `plugins/github-mcp/shared/mcpserver_core.sh` is vendored from `shopwareLabs/bash-mcp-sdk`: never edit it; protocol changes go upstream and arrive via `.mcp-sdk.lock` plus `.github/scripts/vendor-mcp-sdk.sh`.
  - pi extension `.ts` files run under Node type stripping: no `enum`, `namespace`, parameter properties, or other non-erasable syntax.
  - A new runtime file outside the root `package.json` `files` globs is missing from the npm package, and no test surfaces it; check the file list of `npm pack --dry-run`.
  - Servers branch on `GITHUB_MCP_HOST` and hooks derive `HOOK_HOST` from `CLAUDE_PROJECT_DIR` then `GITHUB_MCP_HOST`; runtime scripts stay shared across Claude Code, Codex, and pi.
  - Adding or removing a plugin, skill, agent, command, MCP server, or hook requires running `.github/scripts/update-issue-templates.sh`; CI fails on stale issue-template dropdowns.
  - Read config through `github_mcp_config_value`; never add `2>/dev/null || echo <default>` around config `jq`, because malformed config must fail instead of silently changing enforcement or tool output.
  - Pass server-qualified tool names (`mcp__gh-tooling__<tool>` or `mcp__gh-tooling-write__<tool>`) to `block_tool`, so Claude Code and Codex display names qualify; bare names only work through pi's rewrite path.
- `comments.preserve_patterns` =
  - `# shellcheck disable=…` and `# shellcheck source=…` directives, preserving justification comments where present
  - The tool-list header line in `plugins/github-mcp/mcp-server-gh/lib/*.sh` (`# Tools: <names>`, `# Read: <names>`, or `# Write: <names>`)
- `domain.terms` = `read server`, `write server`, `gh-tooling`, `gh-tooling-write` (server IDs; distinct from the plugin name `github-mcp`), `host`, `SessionStart directive`, `enforcement`, `escape hatch`, `enforce_mcp_tools`, `enable_write_server`, `block_api_commands`, `block_api_tool_read`, `block_api_tool_write`
- `docs.surfaces` =
  | Surface | Owns | Shape | Single-owner |
  |---|---|---|---|
  | `README.md` | Marketplace pitch, per-host install commands, component summary, pointers into plugin docs | Root README | enforced |
  | `AGENTS.md` | Three-host model, runtime-vs-docs file split, repository architecture, development workflow, version bumps, test commands, pre-release checklist, release and distribution | Architecture document | enforced |
  | `AGENTS.override.md` | Codex root override: delegates to `AGENTS.md` and registers the software-writer extension blocks | LLM override instruction file | enforced |
  | `CLAUDE.md`, `plugins/plugin-setup/CLAUDE.md` | Nothing; a one-line `@AGENTS.md` import. Gitignored and local to each checkout: never the home for a shared fact | LLM pointer file | not applicable |
  | `plugins/github-mcp/README.md` | Configuration keys and lookup order, tool catalog and tool counts, write server, label semantics, enforcement layers, blocked commands, pi notes, troubleshooting, dependencies | Module README | enforced, except the install command blocks in §Quick Start and the opening disclaimer callout: exempt duplicates of the root README because this file is the npm package homepage and must stand alone |
  | `plugins/github-mcp/AGENTS.md` | Plugin file layout, config-loading internals, protocol flow, tool dispatch convention, standard execution block, task-to-file navigation, suite-to-coverage table | Module architecture and navigation document | enforced |
  | `plugins/github-mcp/REFERENCE.md` | Per-tool parameters and examples | Reference | enforced |
  | `plugins/github-mcp/SETUP.md`, `plugins/plugin-setup/skills/github-mcp-setting-up/references/plugin-setup.md` | Interactive setup procedure, permission groups | Guide; byte-identical copy | exempt: kept byte-identical to each other |
  | `plugins/plugin-setup/README.md` | Setup-plugin skill usage and behavior; points to the root README for plugin installation and to `plugins/plugin-setup/AGENTS.md` for skill layout and sync | Module README | enforced |
  | `plugins/plugin-setup/AGENTS.md` | Skill layout, setup-copy sync procedure, design decisions | Module navigation document | enforced |
  | `plugins/github-mcp/CHANGELOG.md`, `plugins/plugin-setup/CHANGELOG.md` | Released changes per version, under `## [Unreleased]` and dated `## [x.y.z] - YYYY-MM-DD` headings | Changelog | exempt: each entry restates what its release changed |

  Runtime prompt text under `plugins/github-mcp/hooks/prompts/*.md` and `plugins/plugin-setup/skills/*/SKILL.md` are runtime files, not documentation surfaces.

## Post-Step-6

After editing a `.sh` file, run `shellcheck --shell=bash` on it; CI lints all of `plugins/`, `plugin-tests/`, and `.github/scripts/`. After editing a `.ts` file, run `npm run typecheck` and `npm run lint`.
