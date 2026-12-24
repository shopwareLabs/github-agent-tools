#!/usr/bin/env bash
# Endpoint blocking for the api_read and api tools inside the servers, so a
# client that runs no enforcement hook is held to the same rules as one that does.

source "$(dirname "${BASH_SOURCE[0]}")/../../shared/api-tool-rules.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../../shared/block-message.sh"

#######################################
# Refuse an api_read or api call whose endpoint has a dedicated tool, when the
# config turns blocking on for that tool. The SDK runs this before every tool
# and answers a non-zero return with an error result carrying the output.
# Globals:
#   GH_TOOLING_CONFIG_FILE, GITHUB_MCP_HOST (read)
# Arguments:
#   $1 tool name, $2 the call's validated arguments JSON.
# Outputs:
#   The block message on stdout when the call is refused.
# Returns:
#   1 when the call is refused, 0 otherwise.
#######################################
mcp_before_tool_call() {
    local is_write
    case "$1" in
        api_read) is_write="false" ;;
        api) is_write="true" ;;
        *) return 0 ;;
    esac

    [[ -n "${GH_TOOLING_CONFIG_FILE:-}" && -f "${GH_TOOLING_CONFIG_FILE}" ]] || return 0
    local blocking_status=0
    if github_mcp_api_tool_blocking "${GH_TOOLING_CONFIG_FILE}" "${is_write}"; then
        blocking_status=0
    else
        blocking_status=$?
    fi
    if [[ ${blocking_status} -eq 1 ]]; then
        return 0
    elif [[ ${blocking_status} -ne 0 ]]; then
        return 1
    fi

    local method has_body endpoint query
    method=$(jq -r '.method // ""' <<<"$2")
    has_body=$(github_mcp_api_has_body "$2")
    method=$(github_mcp_api_effective_method "${method}" "${has_body}" "${is_write}")
    endpoint=$(jq -r '.endpoint // ""' <<<"$2")
    [[ -n "${endpoint}" ]] || return 0
    query=$(github_mcp_api_graphql_query "$2")

    local rule
    rule=$(github_mcp_api_tool_rule "${method}" "${endpoint}" "${is_write}" "${query}") || return 0

    local host="claude"
    case "${GITHUB_MCP_HOST:-}" in
        pi | codex) host="${GITHUB_MCP_HOST}" ;;
        *) ;;
    esac
    github_mcp_block_message "${host}" "${rule%%$'\n'*}" "${rule#*$'\n'}" "api ${method} ${endpoint}"
    return 1
}
