#!/usr/bin/env bash
# MCP API Tool Enforcer
# =========================================================
# Blocks MCP api/api_read tool calls when a dedicated tool exists.
# Controlled by block_api_tool_read and block_api_tool_write in .mcp-gh-tooling.json.
# The endpoint rules live in shared/api-tool-rules.sh; the MCP servers apply the
# same rules to direct calls.
#
# Exit codes:
#   0 - Call allowed
#   2 - Call blocked (message shown to the agent)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"
source "${SCRIPT_DIR}/../../shared/api-tool-rules.sh"

INPUT=$(cat)
resolve_hook_context "${INPUT}"
IFS=$'\t' read -r TOOL_NAME ENDPOINT METHOD < <(
    printf '%s' "${INPUT}" | jq -r '[
        (.tool_name // ""),
        (.tool_input.endpoint // ""),
        (.tool_input.method // "")
    ] | @tsv'
)

# Need endpoint to check
[[ -z "${ENDPOINT}" ]] && exit 0

TOOL_INPUT=$(printf '%s' "${INPUT}" | jq -c '.tool_input // {}')
HAS_BODY=$(github_mcp_api_has_body "${TOOL_INPUT}")
GRAPHQL_QUERY=$(github_mcp_api_graphql_query "${TOOL_INPUT}")

# Determine read vs write server
IS_WRITE="false"
if [[ "${TOOL_NAME}" == *"gh-tooling-write"* || "${TOOL_NAME}" == *"gh_tooling_write"* ]]; then
    IS_WRITE="true"
fi
METHOD=$(github_mcp_api_effective_method "${METHOD}" "${HAS_BODY}" "${IS_WRITE}")

# Load config
load_mcp_config "gh-tooling" || exit 2

[[ -n "${CONFIG_FILE}" && -f "${CONFIG_FILE}" ]] || exit 0
blocking_status=0
if github_mcp_api_tool_blocking "${CONFIG_FILE}" "${IS_WRITE}"; then
    blocking_status=0
else
    blocking_status=$?
fi
if [[ ${blocking_status} -eq 1 ]]; then
    exit 0
elif [[ ${blocking_status} -ne 0 ]]; then
    exit 2
fi

COMMAND="api ${METHOD} ${ENDPOINT}"
if RULE=$(github_mcp_api_tool_rule "${METHOD}" "${ENDPOINT}" "${IS_WRITE}" "${GRAPHQL_QUERY}"); then
    block_tool "${RULE%%$'\n'*}" "${RULE#*$'\n'}"
fi

exit 0
