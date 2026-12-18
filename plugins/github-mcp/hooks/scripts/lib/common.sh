#!/usr/bin/env bash
# Shared functions for MCP tool enforcement hooks
# ================================================
# This library provides common functionality for the hooks that block bash
# commands in favor of MCP tools, on every host.
#
# Usage:
#   source "${SCRIPT_DIR}/lib/common.sh"
#   parse_hook_input
#   load_mcp_config "gh-tooling"
#   # ... pattern matching ...
#   block_tool "mcp__gh-tooling__pr_view" "Description"

# Global variables set by this library:
#   HOOK_INPUT - Raw hook input read from stdin
#   COMMAND - The bash command being checked
#   PROJECT_DIR - Project directory reported by the active host
#   HOOK_HOST - Host inferred from the hook environment (claude/codex/pi)
#   CONFIG_FILE - Path to loaded config file (or empty)
#   ENFORCE_MCP_TOOLS - Whether to enforce MCP tools (true/false)

source "$(dirname "${BASH_SOURCE[0]}")/../../../shared/config-dirs.sh"

#######################################
# Resolve the active host and project directory from hook input.
# Claude Code provides CLAUDE_PROJECT_DIR, which selects claude even when
# GITHUB_MCP_HOST is exported in the shell. Otherwise GITHUB_MCP_HOST=pi or
# codex names the host, and codex is assumed. Codex and pi provide cwd in the
# JSON payload.
# Globals:
#   CLAUDE_PROJECT_DIR, GITHUB_MCP_HOST (read); HOOK_HOST, PROJECT_DIR (set)
# Arguments:
#   $1 raw hook payload JSON.
#######################################
resolve_hook_context() {
    local input="${1:-}"

    if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
        HOOK_HOST="claude"
    elif [[ "${GITHUB_MCP_HOST:-}" == "pi" || "${GITHUB_MCP_HOST:-}" == "codex" ]]; then
        HOOK_HOST="${GITHUB_MCP_HOST}"
    else
        HOOK_HOST="codex"
    fi

    if [[ "$HOOK_HOST" == "claude" ]]; then
        PROJECT_DIR="${CLAUDE_PROJECT_DIR}"
    else
        PROJECT_DIR=""
        if command -v jq &>/dev/null; then
            PROJECT_DIR=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null || true)
        fi
    fi
}

#######################################
# Find a project config in the host config directories, in the order
# github_mcp_config_dirs gives for the active host, then in the project root.
# First match wins.
# Globals:
#   PROJECT_DIR, HOOK_HOST (read); CONFIG_FILE (set, empty when none found)
# Arguments:
#   $1 config prefix, e.g. gh-tooling for .mcp-gh-tooling.json.
#######################################
find_mcp_config() {
    local config_prefix="$1"
    CONFIG_FILE=""

    [[ -z "${PROJECT_DIR:-}" ]] && return 0

    local dir
    while IFS= read -r dir; do
        if [[ -f "${PROJECT_DIR}/${dir}/.mcp-${config_prefix}.json" ]]; then
            CONFIG_FILE="${PROJECT_DIR}/${dir}/.mcp-${config_prefix}.json"
            return 0
        fi
    done < <(github_mcp_config_dirs "${HOOK_HOST:-claude}")

    if [[ -f "${PROJECT_DIR}/.mcp-${config_prefix}.json" ]]; then
        CONFIG_FILE="${PROJECT_DIR}/.mcp-${config_prefix}.json"
    fi
}

#######################################
# Read the hook payload from stdin and extract the bash command it carries.
# Globals:
#   HOOK_INPUT, COMMAND, PROJECT_DIR, HOOK_HOST (set)
# Returns:
#   Exits the hook with 0 when the payload carries no command.
#######################################
parse_hook_input() {
    HOOK_INPUT=$(cat)
    resolve_hook_context "$HOOK_INPUT"
    COMMAND=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.command // empty')
    if [[ -z "$COMMAND" ]]; then
        exit 0
    fi
}

#######################################
# Load the project config and read its enforcement settings.
# Globals:
#   PROJECT_DIR, HOOK_HOST (read, through find_mcp_config);
#   CONFIG_FILE, ENFORCE_MCP_TOOLS (set)
# Arguments:
#   $1 config prefix, e.g. gh-tooling.
# Returns:
#   Exits the hook with 0 when enforce_mcp_tools is false.
#######################################
load_mcp_config() {
    local config_prefix="$1"
    ENFORCE_MCP_TOOLS="true"

    find_mcp_config "$config_prefix"

    if [[ -n "$CONFIG_FILE" ]]; then
        # Check if MCP tool enforcement is disabled (default: true)
        # Note: jq's // operator treats false as falsy, so we check explicitly
        local enforce_value
        enforce_value=$(jq -r 'if .enforce_mcp_tools == false then "false" else "true" end' "$CONFIG_FILE" 2>/dev/null || echo "true")
        if [[ "$enforce_value" == "false" ]]; then
            ENFORCE_MCP_TOOLS="false"
        fi
    fi

    if [[ "$ENFORCE_MCP_TOOLS" == "false" ]]; then
        exit 0
    fi
}

#######################################
# Rewrite the tool argument and description of a pi block message into the
# form a codemode script calls the tools in: tools.mcp__gh_tooling__<tool>(...)
# for a tool tools-read.json declares, tools.mcp__gh_tooling_write__<tool>(...)
# for one tools-write.json declares.
# Arguments:
#   $1 tool argument of block_tool: one or more declared tool names, bare or
#      server-ID qualified, joined by " or ".
#   $2 description.
# Outputs:
#   The rewritten tool argument on the first line, the description after it.
# Returns:
#   Non-zero when a tool catalog cannot be read.
#######################################
rewrite_for_codemode() {
    local catalog_dir
    catalog_dir="$(dirname "${BASH_SOURCE[0]}")/../../../mcp-server-gh"
    jq -nr \
        --arg tool "$1" \
        --arg description "$2" \
        --slurpfile read "${catalog_dir}/tools-read.json" \
        --slurpfile write "${catalog_dir}/tools-write.json" '
        (($read[0].tools | map({key: .name, value: "gh_tooling"}))
            + ($write[0].tools | map({key: .name, value: "gh_tooling_write"}))
            | from_entries) as $servers
        | def call($name): "tools.mcp__\($servers[$name])__\($name)(...)";
          ($tool | split(" or ")
              | map(sub("^mcp__gh[-_]tooling(?:[-_]write)?__"; "") | call(.))
              | join(" or ")),
          # Only names with an underscore: bare words such as search are also parameter names.
          ($description | gsub("(?<word>[A-Za-z0-9_]+)";
              if (.word | contains("_")) and $servers[.word] != null then call(.word) else .word end))'
}

#######################################
# Block the current command and name the MCP tool to use instead, spelled the
# way the active host exposes it. On pi, the tool and the declared tool names
# with an underscore in the description are written as codemode calls.
# Globals:
#   HOOK_HOST, COMMAND (read)
# Arguments:
#   $1 MCP tool name in server-ID form, e.g. mcp__gh-tooling__pr_view.
#   $2 description of what to use instead.
# Outputs:
#   The block message on stderr.
# Returns:
#   Exits the hook with 2, which the host reads as a block.
#######################################
block_tool() {
    local tool="$1"
    local description="$2"
    local display_tool="$tool"
    local instead rewritten

    # Claude Code is the only host that qualifies tool names with the plugin name.
    if [[ "${HOOK_HOST:-claude}" != "claude" ]]; then
        display_tool="${display_tool//gh-tooling-write/gh_tooling_write}"
        display_tool="${display_tool//gh-tooling/gh_tooling}"
    else
        display_tool="${display_tool//mcp__gh-tooling-write__/mcp__plugin_github-mcp_gh-tooling-write__}"
        display_tool="${display_tool//mcp__gh-tooling__/mcp__plugin_github-mcp_gh-tooling__}"
    fi
    instead="Use the ${display_tool} MCP tool instead."

    if [[ "${HOOK_HOST:-claude}" == "pi" ]]; then
        # pi passes a call through on any exit other than 2, so an unreadable catalog keeps the names unrewritten.
        if rewritten=$(rewrite_for_codemode "$tool" "$description" 2>/dev/null); then
            display_tool="${rewritten%%$'\n'*}"
            description="${rewritten#*$'\n'}"
        fi
        instead="Call ${display_tool} from a codemode script instead."
    fi

    {
        echo "${instead}"
        echo ""
        echo "Bad command detected: ${COMMAND}"
        echo ""
        echo "${description}"
    } >&2
    exit 2
}
