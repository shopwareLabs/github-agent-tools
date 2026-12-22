---
name: setting-up-github-mcp-extension
version: 2.2.0
description: Use this skill when the user just installed the github-mcp plugin and needs to configure it, asks "help me set up github-mcp" or for guidance on configuring GitHub tooling for this session, or when the github-mcp MCP tools fail with authentication or missing-repo errors. Verifies the gh CLI is installed and authenticated, checks that jq is available, and optionally creates .mcp-gh-tooling.json to set a default repository, enable the write server, and configure label definitions.
---

# Setting Up the github-mcp Extension

Interactive setup assistant for Claude Code, Codex, and pi. Read references/extension-setup.md for all plugin-specific details including prerequisites, configuration files, validation steps, and post-setup instructions.

## Workflow

### Phase 1: Detect Current State

Identify the active host. Use the Claude Code path when running in Claude Code, the Codex path when running in Codex, and the pi path when running in pi. If the active host cannot be determined, ask the user.

Read the plugin setup guide reference file. It contains all plugin-specific information organized in standard sections.

For each prerequisite listed under `## Prerequisites`:
1. Run its check command (the **Check** field) via Bash
2. Record the result: installed (with version) or missing

For each config file listed under `## Configuration Files`:
1. Determine the project anchor for the active host: on Claude Code use `CLAUDE_PROJECT_DIR`, on Codex and pi use the project directory.
2. If `MCP_GH_TOOLING_CONFIG` is non-empty, record the selected path: an absolute value is used as written and a relative value resolves against the project anchor. Check whether that file exists with a filesystem existence test (`test -f`) via Bash. Record whether it exists. If the file is missing, report the missing override and stop config creation until the user fixes or unsets `MCP_GH_TOOLING_CONFIG`; do not create a project config file the resolver ignores.
3. Otherwise, resolve the anchor to its git worktree root with `git -C <anchor> rev-parse --show-toplevel` when git succeeds; when git fails or is unavailable, use the anchor as given. Check the host directories in priority order (the active host's directory first, then the others in `.claude/`, `.codex/`, `.pi/` order), then the editor directories (`.zed`, `.windsurf`, `.kiro`, `.cursor`, `.cline`, `.amazonq`, `.aiassistant`), then the project root. Check each candidate with a filesystem existence test (`test -f`) via Bash, not a glob, because the config is usually gitignored.
4. If no file exists there and the resolved root has a regular `.git` file, run `git -C <root> worktree list --porcelain` and read only its first record. Use that record's `worktree` path as the main checkout only when the record is not `bare` and that path has a `.git` entry. Search the main checkout in the same location order and record the first matching path as inherited. Otherwise there is no main checkout.
5. Record the discovery result for the file: `missing`, `exists locally`, or `inherited from main checkout`, with the selected path. Report an explicit override separately.

Report findings to the user:
- Active host
- Installed prerequisites with versions
- Missing prerequisites (distinguish required vs optional)
- Existing config files, including the path of any file inherited from the main checkout
- Missing config files

Treat an existing or inherited config as satisfying setup and continue with the remaining phases.
If the config is inherited, report its path and that a worktree-local file at any searched worktree location shadows every inherited setting (`repo`, `enable_write_server`, and `labels`). The user can edit the inherited file directly; this skill only creates missing config files and does not offer to edit an inherited file or create a worktree-local copy.

If everything is already configured, skip to Phase 5 on Claude Code, or Phase 6 on Codex and pi — permissions are offered on Claude Code only.

### Phase 2: Fix Prerequisites

For each missing prerequisite:

1. Tell the user what is missing, what requires it (the **Required by** field), and provide the install link
2. If the prerequisite is marked as optional, ask whether they want to install it. Skip if they decline.
3. For required prerequisites, tell the user to install it and ask them to confirm when done
4. After confirmation, re-run the check command to verify

If a required prerequisite cannot be installed, stop and explain which config files and features depend on it. Do not proceed to Phase 3 for config files that depend on missing prerequisites.

### Phase 3: Create Config Files

For each config file from the guide marked missing in Phase 1:

1. If the file is marked `Required: No`, ask whether the user wants to configure it. Skip if they decline.
2. Read the **Setup Questions** section for this config file
3. Ask each question one at a time, presenting the options and descriptions exactly as written in the guide
4. Skip conditional questions when their condition is not met (conditions are noted in parentheses, e.g., "only if environment = docker")
5. Build the config JSON object from the answers
6. Present the complete config to the user and ask for confirmation
7. Choose the target file. Outside a linked worktree, write the project-root file. Inside a linked worktree with a main checkout, default to the main checkout root so other worktrees inherit the file; ask once before choosing the worktree-local root instead. If the host cannot write outside its cwd, report the main-checkout path for the user to create.

### Phase 4: Plugin Scope Setup (optional)

If the guide has a `## Plugin Scope Setup` section, read it and walk its dialogue. Otherwise skip this phase.

### Phase 5: Configure Permissions (Claude Code only)

On Codex and pi, skip this phase.

Pre-approve the plugin's tools in `.claude/settings.local.json` so the user is not prompted on first use. Read the `## Permission Groups` section of the guide. Each group bundles related tools behind a single question — never ask per individual tool.

1. Check whether `.claude/settings.local.json` exists at the project root. If present, read it with Read. Otherwise treat the starting state as `{"permissions": {"allow": [], "ask": [], "deny": []}}`.

2. For each group listed in the guide:
   - Skip the group if its **Optional** condition is not met (e.g., the related config file was not created, or a dependent feature like `enable_write_server` is disabled).
   - Skip the group silently if every pattern in it is already present in any of the `allow`, `ask`, or `deny` lists.
   - Otherwise ask the user, using the group's name and description. Offer three options — `allow`, `ask`, `deny` — with the group's **Recommended** value as the default.

3. Merge the answers into the settings:
   - Append each selected pattern to the chosen list.
   - Deduplicate: never add a pattern that already exists anywhere in `allow`, `ask`, or `deny`.
   - Never remove, reorder, or move existing entries between lists.
   - Preserve every other key in the file verbatim.

4. Show the user the new entries that will be added (grouped by target list) and ask for confirmation. On confirmation, Write the updated file.

### Phase 6: Validate

Read the `## Validation` section of the guide. For each validation step:

1. Run the described check or MCP tool call using the active host's tool name
2. Report pass or fail
3. If a check fails, diagnose the likely cause and offer to fix it (e.g., default repository not set, hooks not trusted)

### Phase 7: Post-Setup

Read the `## Post-Setup` section of the guide. Report the remaining host-specific steps the user must take (e.g., restarting Claude Code, trusting hooks in Codex, or reloading pi).

## Rules

- Ask one question at a time. Use a structured question tool when the host provides one; otherwise ask in conversation. Never batch multiple questions.
- Skip phases and individual steps that are already satisfied (prerequisite installed, config file exists locally or is inherited, permission pattern already in settings).
- Never proceed to config file creation if a required prerequisite it depends on is missing.
- When `MCP_GH_TOOLING_CONFIG` is non-empty and its file is missing, stop config creation and report the missing path until the user fixes or unsets it.
- Always show the user the complete config content before writing it.
- Configure `.claude/settings.local.json` only on Claude Code; skip permission setup on Codex and pi.
- When updating `.claude/settings.local.json`, only append new entries. Never remove, reorder, or move existing permission entries between lists.
- If validation fails, attempt to diagnose the cause before giving up.
- Use the exact options, descriptions, defaults, and permission groups from the plugin setup guide. Do not improvise.
