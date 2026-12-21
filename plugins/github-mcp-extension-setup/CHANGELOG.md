# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- The setup reference recommends the project root for a new config and tells users to edit
  an inherited file where it was found in the main checkout.

- The setup skill reports the inherited config path and treats that config as satisfying setup.
  If the user asks for different settings, the skill offers to edit the inherited file or,
  after warning that a local file shadows all inherited settings, to create a worktree-local file.

## [2.1.1] - 2026-12-21

### Changed
- The setup reference now states the bash prerequisite as 5.1 or newer, matching the SDK floor, and
  names Linux releases that still ship an older bash.
- The setup reference now states the `gh` prerequisite as 2.97.0 or newer for `project_status_set`.

## [2.1.0] - 2026-12-19

### Added
- Setup works on Claude Code, Codex, and pi. The plugin is listed in the Codex marketplace and
  its skill ships in the root pi package, where `/skill:setting-up-github-mcp-extension` runs it.
  The skill detects the active host, pre-approves permissions only on Claude Code, names the
  host-specific MCP tool forms during validation, and reports host-specific post-setup steps.

## [2.0.0] - 2026-12-19

### Changed
- Renamed the plugin from `plugin-setup` to `github-mcp-extension-setup` and the skill from
  `github-mcp-setting-up` to `setting-up-github-mcp-extension`. The skill's reference file moved
  from `references/plugin-setup.md` to `references/extension-setup.md`.
- The setup reference (`references/extension-setup.md`) now includes the `comment_edit` permission
  pattern, and the description of its "PR reviews and comments" group now mentions editing an
  existing comment.

## [1.0.0] - 2026-07-13

### Added
- Initial release. Bundles the `github-mcp-setting-up` skill, which walks users through
  configuring the `github-mcp` plugin: verifies the `gh` CLI is installed and authenticated,
  checks `jq`, optionally creates `.mcp-gh-tooling.json` (default repo, write server, label
  definitions), pre-approves the MCP tool permissions in `.claude/settings.local.json`, and
  reports remaining manual steps. The skill's `references/plugin-setup.md` is a byte-identical
  copy of `plugins/github-mcp/SETUP.md`. Extracted from the `plugin-setup` plugin in
  `shopwareLabs/ai-coding-tools`, trimmed to the github-mcp skill only.
