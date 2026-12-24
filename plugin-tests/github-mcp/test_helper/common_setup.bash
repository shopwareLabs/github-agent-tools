#!/bin/bash
# Test fixtures for the github-mcp plugin suites.
#
# Naming: PLUGIN_NAME "github-mcp" is the plugin/directory identity. The MCP
# servers it ships keep the server identity "gh-tooling"/"gh-tooling-write",
# and the runtime config file is .mcp-gh-tooling.json — do not conflate them.

load "${BATS_TEST_DIRNAME}/../test_helper/common_setup"

# Plugin under test — the one line to change when copying this helper for a
# new plugin.
PLUGIN_NAME="github-mcp"

# Standard plugin layout, derived from PLUGIN_NAME. Consumed by the .bats
# files instead of re-hardcoding plugins/<name>/ paths per file.
PLUGIN_DIR="${REPO_ROOT}/plugins/${PLUGIN_NAME}"
SCRIPTS_DIR="${PLUGIN_DIR}/hooks/scripts"
SESSION_SCRIPT="${SCRIPTS_DIR}/session-start.sh"
SHARED_DIR="${PLUGIN_DIR}/shared"

# This plugin's MCP server component roots.
GH_SERVER_DIR="${PLUGIN_DIR}/mcp-server-gh"
GH_LIB_DIR="${GH_SERVER_DIR}/lib"

# Canned gh answer for the tool-function suites. A suite's gh() stub records
# whatever its tests assert on, then answers through this: GH_STUB_STDERR on
# stderr, GH_STUB_OUTPUT on stdout, exit status GH_STUB_EXIT.
gh_stub_respond() {
    [[ -n "${GH_STUB_STDERR:-}" ]] && printf '%s\n' "${GH_STUB_STDERR}" >&2
    [[ -n "${GH_STUB_OUTPUT:-}" ]] && printf '%s\n' "${GH_STUB_OUTPUT}"
    return "${GH_STUB_EXIT:-0}"
}

# Answer the issue-number preflight the issue-targeted write tools run before
# their write: gh api repos/<repo>/issues/<n> --jq 'has("pull_request")'.
# Prints GH_STUB_LOOKUP_OUTPUT (an issue unless a test sets "true"); the call
# goes to GH_LOOKUP_ARGS_FILE, so GH_ARGS_FILE keeps only the write. Returns 1
# for any other gh call, so a stub's gh() reads:
#   gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
# After expect_issue_lookup, the call must be exactly the expected one, each
# argument intact. A different call is written to the mismatch file that
# teardown turns into a failure: `fail` inside `run` would only print.
gh_stub_issue_lookup() {
    [[ "$1" == "api" && "$*" == *'has("pull_request")'* ]] || return 1
    printf '%s\n' "$*" > "${GH_LOOKUP_ARGS_FILE:-/dev/null}"
    if [[ -n "${GH_LOOKUP_EXPECT_REPO:-}" ]]; then
        local expected actual
        expected=$(printf '<%s>' api "repos/${GH_LOOKUP_EXPECT_REPO}/issues/${GH_LOOKUP_EXPECT_NUMBER}" --jq 'has("pull_request")')
        actual=$(printf '<%s>' "$@")
        [[ "${actual}" == "${expected}" ]] \
            || printf 'expected %s, got %s\n' "${expected}" "${actual}" >> "${BATS_TEST_TMPDIR}/gh_lookup_mismatch"
    fi
    [[ -z "${GH_STUB_LOOKUP_STDERR:-}" ]] || printf '%s\n' "${GH_STUB_LOOKUP_STDERR}" >&2
    [[ -z "${GH_STUB_LOOKUP_OUTPUT:-}" ]] || printf '%s\n' "${GH_STUB_LOOKUP_OUTPUT}"
    return 0
}

# Require the issue-number preflight to read this repository and number;
# `{owner}/{repo}` stands for the placeholders gh fills from the git context.
# Args: $1=owner/repo, $2=number
expect_issue_lookup() {
    GH_LOOKUP_EXPECT_REPO="$1"
    GH_LOOKUP_EXPECT_NUMBER="$2"
}

# Assert the stub answered at least one issue-number preflight.
assert_issue_lookup_ran() {
    [[ -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "no issue lookup ran"
}

# Make the issue-number preflight fail the way gh api does for a missing
# issue: the JSON error body on stdout, the reason on stderr, exit status 1.
gh_stub_lookup_not_found() {
    GH_STUB_LOOKUP_OUTPUT='{"message":"Not Found","documentation_url":"https://docs.github.com/rest/issues/issues#get-an-issue","status":"404"}'
    GH_STUB_LOOKUP_STDERR="gh: Not Found (HTTP 404)"
    GH_STUB_LOOKUP_EXIT=1
}

# Answer `gh project list` for an owner with 35 projects, "Project 1" to
# "Project 35", the way gh caps the list: the first --limit (or -L) projects,
# or 30 when the call sets no limit.
gh_stub_project_list() {
    local limit=30
    while (($#)); do
        case "$1" in
            --limit | -L) limit="$2"; shift ;;
            *) ;;
        esac
        shift
    done
    jq -nc --argjson limit "${limit}" \
        '{projects: [range(1; 36) | {number: ., title: "Project \(.)"}][:$limit]}'
}

# Clear the canned gh answer; call from setup() so no test inherits another's.
reset_gh_stub() {
    GH_STUB_OUTPUT=""
    GH_STUB_STDERR=""
    GH_STUB_EXIT=0
    GH_STUB_LOOKUP_OUTPUT="false"
    GH_STUB_LOOKUP_STDERR=""
    GH_STUB_LOOKUP_EXIT=0
    GH_LOOKUP_EXPECT_REPO=""
    GH_LOOKUP_EXPECT_NUMBER=""
}

# Print one JSON-RPC 2.0 request line for piping into a server script.
# Args: $1=method, $2=id, $3=params JSON (default: {})
jsonrpc_request() {
    local method="$1" id="$2" params="${3:-}"
    [[ -n "${params}" ]] || params='{}'
    jq -nc --arg method "${method}" --argjson id "${id}" --argjson params "${params}" \
        '{jsonrpc: "2.0", id: $id, method: $method, params: $params}'
}

# Default setup: enforcement enabled, written under the server/config identity.
# Override CONFIG_PREFIX in a test file to target a different config file, or
# define a custom setup() (tool-function suites do) to replace this entirely.
setup() {
    setup_config "${CONFIG_PREFIX:-gh-tooling}" '{"enforce_mcp_tools": true}'
}

# The root helper's teardown (env unsets), kept under another name because the
# teardown below replaces it.
eval "_root_teardown()$(declare -f teardown | tail -n +2)"

# Fail the test when the stub saw an issue lookup other than the expected one.
teardown() {
    _root_teardown
    local mismatch="${BATS_TEST_TMPDIR}/gh_lookup_mismatch"
    [[ ! -f "${mismatch}" ]] || fail "unexpected issue lookup: $(cat "${mismatch}")"
}
