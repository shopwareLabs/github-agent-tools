## Named-value assignments

- `project.stacks` =
  - `bash` — `plugins/**/*.sh`, `.github/scripts/**/*.sh`, `plugin-tests/**/*.{bats,bash,sh}`
  - `typescript` — `plugins/github-mcp/pi/*.ts`, `plugin-tests/github-mcp/pi/*.ts`; executed directly by Node ≥22.19 type stripping, no build step (`tsconfig.json`: `erasableSyntaxOnly`, `allowImportingTsExtensions`; relative imports keep the `.ts` extension)
- `tests.frameworks` =
  - BATS (bats-core 1.14.0, bats-support 0.3.0, bats-assert 2.2.4), for every `plugin-tests/**/*.bats`. `.github/scripts/setup-bats.sh` installs all three into `.bats/` for local runs; in CI `bats-core/bats-action` puts `bats` on `PATH` and installs bats-support and bats-assert into `.bats/` (`support-path` / `assert-path`). Run locally with `.bats/bats-core/bin/bats -r plugin-tests/` after the one-time setup. Every suite opens with `bats_require_minimum_version 1.11.0` and `# bats file_tags=github-mcp[,<area>[,<sub-area>]]`.
  - `node:test` for `plugin-tests/github-mcp/pi/*.test.ts`. `npm test` runs the top-level files matching `plugin-tests/github-mcp/pi/*.test.ts`; type-checked by `npm run typecheck`.
- `tests.skip_subjects` =
  - `plugins/github-mcp/shared/mcpserver_core.sh` — the vendored SDK's own argument validation and logging are tested upstream in `shopwareLabs/bash-mcp-sdk`; tests of the shipped `tools-read.json` / `tools-write.json` schemas against that validator remain in scope.
- `tests.fixture_sources` =
  - `plugin-tests/test_helper/common_setup.bash` — `_get_repo_root` sets `REPO_ROOT`; unsets `PLUGIN_ROOT`, `CLAUDE_PROJECT_DIR`, `GITHUB_MCP_HOST`, `MCP_GH_TOOLING_CONFIG`, and `PROJECT_ROOT`; exports `GIT_CEILING_DIRECTORIES` from `BATS_RUN_TMPDIR` when set; loads bats-support and bats-assert; `run_hook`, `assert_hook_blocks`, `setup_config`, `setup_codex_config`, `write_project_config`, `teardown`.
  - `plugin-tests/github-mcp/test_helper/common_setup.bash` — `PLUGIN_NAME="github-mcp"`, `PLUGIN_DIR`, `SCRIPTS_DIR`, `SESSION_SCRIPT`, `SHARED_DIR`, `GH_SERVER_DIR`, `GH_LIB_DIR`, and the default `setup()`/`teardown()`; `setup()` calls `setup_config "${CONFIG_PREFIX:-gh-tooling}"` so a test can set `CONFIG_PREFIX` to target another config file; load it with `load 'test_helper/common_setup'` instead of hardcoding `plugins/github-mcp/` paths.
  - `plugin-tests/github-mcp/test_helper/config_fixtures.bash` — throwaway git fixtures for config resolution: main checkouts (including a path with a space), linked worktrees with absolute and relative `.git` pointers, modern submodule, separate-git-dir, and bare-repository layouts, non-git directories, symlinked, trailing-slash, and case-differing anchor spellings, and failing-git stubs. Fixtures live under `BATS_TEST_TMPDIR` with git isolated from user and system configuration and identity, so tests never mutate the developer's repository.
  - Stubbing `gh` in tool-function suites: a per-suite `gh()` function override captures the arguments tests assert on. Suites using the canned answer call `reset_gh_stub` in `setup()` and answer through `gh_stub_respond` (`GH_STUB_OUTPUT`, `GH_STUB_STDERR`, `GH_STUB_EXIT`); suites that need custom routing may define a plain `gh()` override.
  - JSON-RPC requests to `server-read.sh` / `server-write.sh`: `jsonrpc_request <method> <id> [params-json]` from the same helper, never a hand-formatted JSON string.
  - `node:test`: `plugin-tests/github-mcp/pi/fake-pi.ts` exports `registerOnFakePi` and `Handler`; `index.test.ts` copies the plugin parts into a temp dir before rewriting scripts; per-test temp directories use `mkdtempSync(join(tmpdir(), …))` and are removed in `t.after`.
- `tests.parallelism` = BATS runs in parallel across files in CI (`bats --timing -j "$(nproc)" --no-parallelize-within-files -r plugin-tests/`; both workflows install GNU parallel), so files run concurrently while tests within a file run serially. `node:test` runs the two matching test files concurrently by default and neither sets `concurrency`. Write every test to stay correct under `bats --jobs` and concurrent Node files: per-test state lives in `BATS_TEST_TMPDIR` or a per-test temp directory, `setup_file` state in `BATS_FILE_TMPDIR`, and nothing under `PLUGIN_DIR`, `GH_SERVER_DIR`, or `SCRIPTS_DIR` is mutated in place — copy it into the temp directory first, as `plugin-tests/github-mcp/server_startup_tools_list.bats` does.

## Pre-Step-2

Read `plugins/github-mcp/AGENTS.md` §Testing and place the test in the suite that table assigns to the behavior's area. When creating a new suite, add its row to that table.

## Post-Step-6

Run `shellcheck --shell=bash` on every edited `.sh`, `.bats`, or `.bash` file; CI lints all of `plugins/`, `plugin-tests/`, and `.github/scripts/`. Suppress ShellCheck findings caused by BATS scaffolding (SC2034, SC2154, SC2329) in `plugin-tests/.shellcheckrc`, not the root `.shellcheckrc`; ShellCheck reads only the nearest rcfile, so that file repeats the root settings. After editing a `.ts` test or fixture, run `npm run typecheck` and `npm run lint`; `eslint.config.mjs` carries a dedicated block for `plugin-tests/**/*.ts`.
