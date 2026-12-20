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
source "$(dirname "${BASH_SOURCE[0]}")/../../../shared/block-message.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../../../shared/config-file.sh"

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
        if ! enforce_value=$(github_mcp_config_value "$CONFIG_FILE" 'if .enforce_mcp_tools == false then "false" else "true" end' "true"); then
            return 1
        fi
        if [[ "$enforce_value" == "false" ]]; then
            ENFORCE_MCP_TOOLS="false"
        fi
    fi

    if [[ "$ENFORCE_MCP_TOOLS" == "false" ]]; then
        exit 0
    fi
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
    github_mcp_block_message "${HOOK_HOST:-claude}" "$1" "$2" "${COMMAND}" >&2
    exit 2
}
