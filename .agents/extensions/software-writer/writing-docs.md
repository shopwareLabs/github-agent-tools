## Named-value assignments

- `docs.surfaces` =
  | Surface | Owns | Shape | Single-owner |
  |---|---|---|---|
  | `README.md` | Marketplace pitch, per-host install commands, component summary, pointers into plugin docs | Root README | enforced |
  | `AGENTS.md` | Three-host model, runtime-vs-docs file split, repository architecture, development workflow, version bumps, test commands, pre-release checklist, release and distribution | Architecture document | enforced |
  | `AGENTS.override.md` | Codex root override: delegates to `AGENTS.md` and registers the software-writer extension blocks | LLM override instruction file | enforced |
  | `CLAUDE.md`, `plugins/github-mcp-extension-setup/CLAUDE.md` | Nothing; a one-line `@AGENTS.md` import. Gitignored and local to each checkout: never the home for a shared fact | LLM pointer file | not applicable |
  | `plugins/github-mcp/README.md` | Configuration keys and lookup order, tool catalog and tool counts, write server, label semantics, enforcement layers, blocked commands, pi notes, troubleshooting, dependencies | Module README | enforced, except the install command blocks in §Quick Start and the opening disclaimer callout: exempt duplicates of the root README because this file is the npm package homepage and must stand alone |
  | `plugins/github-mcp/AGENTS.md` | Plugin file layout, config-loading internals, protocol flow, tool dispatch convention, standard execution block, task-to-file navigation, suite-to-coverage table | Module architecture and navigation document | enforced |
  | `plugins/github-mcp/REFERENCE.md` | Per-tool parameters and examples | Reference | enforced |
  | `plugins/github-mcp/SETUP.md`, `plugins/github-mcp-extension-setup/skills/setting-up-github-mcp-extension/references/extension-setup.md` | Interactive setup procedure, permission groups | Guide; byte-identical copy | exempt: kept byte-identical to each other |
  | `plugins/github-mcp-extension-setup/README.md` | Extension setup plugin skill usage and behavior; points to the root README for plugin installation and to `plugins/github-mcp-extension-setup/AGENTS.md` for skill layout and sync | Module README | enforced |
  | `plugins/github-mcp-extension-setup/AGENTS.md` | Skill layout, setup-copy sync procedure, design decisions | Module navigation document | enforced |
  | `plugins/github-mcp/CHANGELOG.md`, `plugins/github-mcp-extension-setup/CHANGELOG.md` | Released changes per version, under `## [Unreleased]` and dated `## [x.y.z] - YYYY-MM-DD` headings | Changelog | exempt: each entry restates what its release changed |

  Runtime prompt text under `plugins/github-mcp/hooks/prompts/*.md` and `plugins/github-mcp-extension-setup/skills/*/SKILL.md` are runtime files, not documentation surfaces.
- `docs.pointer_file` = `CLAUDE.md` — a gitignored, per-checkout single `@AGENTS.md` line; each `AGENTS.md` opens with `@README.md`, while `AGENTS.override.md` begins by instructing the agent to read `AGENTS.md`
- `docs.jargon_home` = `AGENTS.md`
- `docs.changelog` = `plugins/github-mcp/CHANGELOG.md` and `plugins/github-mcp-extension-setup/CHANGELOG.md`; Keep a Changelog with an `## [Unreleased]` section and dated `## [x.y.z] - YYYY-MM-DD` entries; the latest released version matches its plugin manifest version

## Post-Step-5

After editing `plugins/github-mcp/SETUP.md`, follow the sync procedure in `plugins/github-mcp-extension-setup/AGENTS.md` §The skill, then confirm the copy with `cmp plugins/github-mcp/SETUP.md plugins/github-mcp-extension-setup/skills/setting-up-github-mcp-extension/references/extension-setup.md`.

When the change documents altered tool behavior, confirm both `plugins/github-mcp/README.md` and `plugins/github-mcp/REFERENCE.md` were updated.
