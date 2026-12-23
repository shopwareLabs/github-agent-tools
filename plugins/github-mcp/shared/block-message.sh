#!/usr/bin/env bash
# Block message that names the MCP tool to use instead, shared by the
# enforcement hooks and the MCP servers.

#######################################
# Rewrite the tool argument and description of a pi block message into the
# form a codemode script calls the tools in: tools.mcp__gh_tooling__<tool>(...)
# for a tool tools-read.json declares, tools.mcp__gh_tooling_write__<tool>(...)
# for one tools-write.json declares.
# Arguments:
#   $1 tool argument of github_mcp_block_message: one or more declared tool
#      names, bare or server-ID qualified, joined by " or ".
#   $2 description.
# Outputs:
#   The rewritten tool argument on the first line, the description after it.
# Returns:
#   Non-zero when a tool catalog cannot be read.
#######################################
rewrite_for_codemode() {
    local catalog_dir
    catalog_dir="$(dirname "${BASH_SOURCE[0]}")/../mcp-server-gh"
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
# Print the message that blocks a command and names the MCP tool to use
# instead, spelled the way the host exposes it. On pi, the tool and the
# declared tool names with an underscore in the description are written as
# codemode calls.
# Arguments:
#   $1 host: claude, codex, or pi. Any value other than claude spells server
#      IDs the way Codex and pi sanitize them.
#   $2 MCP tool name, bare or in server-ID form, e.g. mcp__gh-tooling__pr_view.
#   $3 description of what to use instead.
#   $4 the blocked command, as shown to the agent.
# Outputs:
#   The block message on stdout.
#######################################
github_mcp_block_message() {
    local host="$1"
    local tool="$2"
    local description="$3"
    local command="$4"
    local display_tool="${tool}"
    local instead rewritten

    # Claude Code is the only host that qualifies tool names with the plugin name.
    if [[ "${host}" != "claude" ]]; then
        display_tool="${display_tool//gh-tooling-write/gh_tooling_write}"
        display_tool="${display_tool//gh-tooling/gh_tooling}"
    else
        display_tool="${display_tool//mcp__gh-tooling-write__/mcp__plugin_github-mcp_gh-tooling-write__}"
        display_tool="${display_tool//mcp__gh-tooling__/mcp__plugin_github-mcp_gh-tooling__}"
    fi
    instead="Use the ${display_tool} MCP tool instead."

    if [[ "${host}" == "pi" ]]; then
        # An unreadable catalog keeps the names unrewritten: a failure here would end a pi hook with a status other than 2, which pi reads as allow.
        if rewritten=$(rewrite_for_codemode "${tool}" "${description}" 2>/dev/null); then
            display_tool="${rewritten%%$'\n'*}"
            description="${rewritten#*$'\n'}"
        fi
        instead="Call ${display_tool} from a codemode script instead."
    fi

    echo "${instead}"
    echo ""
    echo "Bad command detected: ${command}"
    echo ""
    echo "${description}"
}
