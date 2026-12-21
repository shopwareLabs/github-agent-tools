# GitHub MCP Extension Setup

Interactive setup skill for the [`github-mcp`](../github-mcp) plugin on Claude Code, Codex, and pi. Install it alongside `github-mcp` and run the setup skill to walk through configuration. Uninstall it once setup is complete to keep the skill description surface small.

## ⚡ Quick Start

### Claude Code

```bash
/plugin install github-mcp-extension-setup@github-agent-tools
```

Then ask Claude to set up the plugin you just installed:

```
Help me set up github-mcp
```

### Codex

```bash
codex plugin add github-mcp-extension-setup@github-agent-tools
```

Start a new Codex task and ask Codex to *"set up github-mcp"*.

### pi

The root `@shopwarelabs/github-agent-tools` package ships this skill. From the project root, run:

```
/skill:setting-up-github-mcp-extension
```

## 🧩 Skills

| Skill                              | Trigger                   | Source plugin |
|------------------------------------|---------------------------|---------------|
| `setting-up-github-mcp-extension`  | "set up github-mcp"       | `github-mcp`  |

The skill checks prerequisites (`gh`, `jq`), creates a missing `.mcp-gh-tooling.json`, recognizes an existing or inherited config, pre-approves the MCP tool permissions in `.claude/settings.local.json` on Claude Code, validates the result, and reports the remaining host-specific manual steps.

## 🔗 How it stays in sync

The skill's reference file (`skills/setting-up-github-mcp-extension/references/extension-setup.md`) is a byte-identical copy of the source plugin's `SETUP.md`. To update the setup guide, edit `plugins/github-mcp/SETUP.md`, then copy it over the reference file.

## ⚖️ License

MIT
