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
    # shellcheck disable=SC2312  # a jq failure leaves the endpoint empty, which the hook allows
    printf '%s' "${INPUT}" | jq -r '[
        (.tool_name // ""),
        (.tool_input.endpoint // ""),
        (.tool_input.method // "")
    ] | @tsv'
)

# Need endpoint to check
[[ -z "${ENDPOINT}" ]] && exit 0

TOOL_INPUT=$(printf '%s' "${INPUT}" | jq -c '.tool_input // {}')
# shellcheck disable=SC2311  # helper is a single command, so errexit cannot differ
HAS_BODY=$(github_mcp_api_has_body "${TOOL_INPUT}")
# shellcheck disable=SC2311  # helper is a single command, so errexit cannot differ
GRAPHQL_QUERY=$(github_mcp_api_graphql_query "${TOOL_INPUT}")

# Determine read vs write server
IS_WRITE="false"
if [[ "${TOOL_NAME}" == *"gh-tooling-write"* || "${TOOL_NAME}" == *"gh_tooling_write"* ]]; then
    IS_WRITE="true"
fi
# shellcheck disable=SC2311  # helper is a single command, so errexit cannot differ
METHOD=$(github_mcp_api_effective_method "${METHOD}" "${HAS_BODY}" "${IS_WRITE}")

# Load config
# shellcheck disable=SC2310  # load_mcp_config returns its status explicitly
load_mcp_config "gh-tooling" || exit 2

[[ -n "${CONFIG_FILE}" && -f "${CONFIG_FILE}" ]] || exit 0
blocking_status=0
# shellcheck disable=SC2310  # github_mcp_api_tool_blocking returns blocking status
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
# shellcheck disable=SC2310,SC2311  # github_mcp_api_tool_rule returns a rule or failure status
if RULE=$(github_mcp_api_tool_rule "${METHOD}" "${ENDPOINT}" "${IS_WRITE}" "${GRAPHQL_QUERY}"); then
    block_tool "${RULE%%$'\n'*}" "${RULE#*$'\n'}"
fi

exit 0
