#!/usr/bin/env bash
# GitHub CLI MCP Server
# Wraps the gh CLI for GitHub operations: PRs, issues, CI runs, jobs, commits, search

set -euo pipefail
shopt -s inherit_errexit 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED_DIR="$(cd "${SCRIPT_DIR}/../shared" && pwd)"

MCP_CONFIG_FILE="${SCRIPT_DIR}/config-read.json"
MCP_TOOLS_LIST_FILE="${SCRIPT_DIR}/tools-read.json"
MCP_LOG_FILE="${SCRIPT_DIR}/server.log"

PROJECT_ROOT_OVERRIDE="${PROJECT_ROOT:-}"
PROJECT_ROOT="${PROJECT_ROOT:-$(pwd)}"

export SCRIPT_DIR SHARED_DIR MCP_CONFIG_FILE MCP_TOOLS_LIST_FILE MCP_LOG_FILE PROJECT_ROOT

source "${SHARED_DIR}/mcpserver_core.sh"

# Optional configuration - gh-tooling does not require a config file.
# Config provides defaults (e.g. default repo) but is not mandatory.
GH_TOOLING_CONFIG_FILE=""
GH_DEFAULT_REPO=""

_read_gh_config() {
    if [[ -z "${GH_TOOLING_CONFIG_FILE}" ]] || [[ ! -f "${GH_TOOLING_CONFIG_FILE}" ]]; then
        return 0
    fi
    GH_DEFAULT_REPO=$(github_mcp_config_value "${GH_TOOLING_CONFIG_FILE}" '.repo // empty' "") || exit 1
    log "INFO" "Default repo from config: ${GH_DEFAULT_REPO:-<none>}"

    local log_file_val
    log_file_val=$(github_mcp_config_value "${GH_TOOLING_CONFIG_FILE}" '.log_file // empty' "") || exit 1
    _configure_extra_log_file "${log_file_val}"
}

export GH_DEFAULT_REPO GH_TOOLING_CONFIG_FILE

source "${SCRIPT_DIR}/lib/common.sh"
source "${SCRIPT_DIR}/lib/graphql.sh"
source "${SCRIPT_DIR}/lib/review_json.sh"
source "${SCRIPT_DIR}/lib/pr_anchors.sh"
source "${SCRIPT_DIR}/lib/review_validate.sh"
source "${SCRIPT_DIR}/lib/threads.sh"
source "${SCRIPT_DIR}/lib/review_read.sh"
source "${SCRIPT_DIR}/lib/review_snapshot.sh"
source "${SCRIPT_DIR}/lib/pr.sh"
source "${SCRIPT_DIR}/lib/issue.sh"
source "${SCRIPT_DIR}/lib/issue_schema.sh"
source "${SCRIPT_DIR}/lib/run.sh"
source "${SCRIPT_DIR}/lib/job.sh"
source "${SCRIPT_DIR}/lib/commit.sh"
source "${SCRIPT_DIR}/lib/search.sh"
source "${SCRIPT_DIR}/lib/api.sh"
source "${SCRIPT_DIR}/lib/before_tool_call.sh"
source "${SCRIPT_DIR}/lib/repo.sh"
source "${SCRIPT_DIR}/lib/release.sh"
source "${SCRIPT_DIR}/lib/label.sh"
source "${SCRIPT_DIR}/lib/project.sh"

trap 'log "ERROR" "Unexpected error on line ${LINENO}"' ERR

_load_gh_config "${PROJECT_ROOT_OVERRIDE}" "No .mcp-gh-tooling.json found - using defaults (no default repo)"
_read_gh_config
_gh_require_tools_list

log "INFO" "======================================"
log "INFO" "GitHub CLI MCP Server starting"
log "INFO" "Script dir: ${SCRIPT_DIR}"
log "INFO" "Project root: ${PROJECT_ROOT}"
log "INFO" "Default repo: ${GH_DEFAULT_REPO:-<none>}"
log "INFO" "Extra log: ${MCP_EXTRA_LOG_FILE:-<none>}"
log "INFO" "======================================"

run_mcp_server "$@"
