![GitHub Agent Tools](./.github/assets/social-preview.png)

# GitHub Agent Tools

[![CI](https://img.shields.io/github/actions/workflow/status/shopwareLabs/github-agent-tools/ci.yml?branch=main&logo=github&label=CI)](https://github.com/shopwareLabs/github-agent-tools/actions/workflows/ci.yml)
[![npm](https://img.shields.io/npm/v/@shopwarelabs/github-agent-tools?logo=npm&logoColor=white)](https://www.npmjs.com/package/@shopwarelabs/github-agent-tools)
[![bash 4.1+](https://img.shields.io/badge/bash-4.1%2B-4EAA25?logo=gnubash&logoColor=white)](./plugins/github-mcp/README.md#dependencies)
[![jq 1.7+](https://img.shields.io/badge/jq-1.7%2B-0E5E8E)](./plugins/github-mcp/README.md#dependencies)
[![License: MIT](https://img.shields.io/github/license/shopwareLabs/github-agent-tools)](./LICENSE)

[![Claude Code plugin](https://img.shields.io/badge/Claude_Code-plugin-D97757)](#claude-code)
[![Codex plugin](https://img.shields.io/badge/Codex-plugin-000000)](#codex)
[![Pi Package](https://img.shields.io/badge/Pi-Package-6366F1)](#pi)

> **Experimental Community Project**: Maintained by Shopware Labs, not an official Shopware product. Not affiliated with, endorsed by, or sponsored by GitHub, Anthropic, OpenAI, or any other platform or AI provider. Provider and product names are used only to describe compatibility. Provided as-is without warranty.

GitHub CLI tools for AI coding agents. Wraps the GitHub CLI (`gh`) behind MCP servers — pull requests, issues, CI runs, jobs, commits, search, labels, projects, releases, and repository file browsing — as first-class MCP tools, with hook-based enforcement that keeps the agent on the tools instead of raw `gh` bash calls.

The MCP servers use the assistant-neutral [Model Context Protocol](https://modelcontextprotocol.io/) and can be integrated with MCP-capable coding agents. This repository provides tested `github-mcp` plugin packaging for [Claude Code](https://docs.claude.com/en/docs/claude-code/plugins), [Codex](https://learn.chatgpt.com/docs/build-plugins), and [pi](https://pi.dev).

## ⚡ Quick Start

**Packaged plugin requirements:** `gh` CLI authenticated (`gh auth login`), `jq`, and [Claude Code](https://docs.claude.com/en/docs/claude-code), [Codex](https://developers.openai.com/codex/cli/), or [pi](https://pi.dev) in a [supported version](plugins/github-mcp/README.md#supported-versions).

### Claude Code

```bash
/plugin marketplace add shopwareLabs/github-agent-tools
/plugin install github-mcp@github-agent-tools
```

Restart Claude Code after installation for the MCP servers to initialize.

Optional setup: install `github-mcp-extension-setup@github-agent-tools` with `/plugin install github-mcp-extension-setup@github-agent-tools`, ask Claude to *"set up github-mcp"*, then uninstall it when setup is complete.

### Codex

```bash
codex plugin marketplace add shopwareLabs/github-agent-tools
codex plugin add github-mcp@github-agent-tools
```

Start a new Codex task after installation. Open `/hooks` to review and trust the bundled enforcement hooks; Codex skips untrusted plugin hooks.

Optional setup: run `codex plugin add github-mcp-extension-setup@github-agent-tools`, then ask Codex to *"set up github-mcp"*. Uninstall the setup plugin when setup is complete.

### pi

Install from npm:

```bash
pi install npm:@shopwarelabs/github-agent-tools
```

Or install from git:

```bash
pi install git:github.com/shopwareLabs/github-agent-tools
```

Run one of the two, never both: installing from both sources loads the extension twice.

A new pi session or `/reload` loads the package.

The package also ships the `setting-up-github-mcp-extension` skill. Run `/skill:setting-up-github-mcp-extension` from the project root to configure `.mcp-gh-tooling.json` interactively.

The read server (`gh-tooling`) is always active. The write server (`gh-tooling-write`) is opt-in via `enable_write_server: true` in a `.mcp-gh-tooling.json` config file. Configuration is optional — the read server works out of the box when `gh` is authenticated.


## 🧩 What's Inside

| Component  | Description                                                                                          |
|------------|------------------------------------------------------------------------------------------------------|
| 🔌 MCP     | Two servers: `gh-tooling` (read tools) and `gh-tooling-write` (write tools, gated)                    |
| 🪝 Hooks   | SessionStart directive + PreToolUse enforcement that redirects `gh` bash calls to the MCP tools       |
| 🧭 Setup   | Optional interactive setup skill for Claude Code, Codex, and pi                                |

See [plugins/github-mcp/README.md](./plugins/github-mcp/README.md) for full configuration, the complete tool reference, and troubleshooting. See [plugins/github-mcp/REFERENCE.md](./plugins/github-mcp/REFERENCE.md) for per-tool parameter docs.

## 🧪 Testing

```bash
# One-time: install BATS locally
./.github/scripts/setup-bats.sh

# Run the suites
.bats/bats-core/bin/bats -r plugin-tests/
```

## ⚖️ License

[MIT](./LICENSE).
