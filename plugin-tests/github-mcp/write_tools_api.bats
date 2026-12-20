#!/usr/bin/env bats
# bats file_tags=github-mcp,write-tools,api
# Tests for the api tool's request body: the gh arguments, the stdin payload,
# the method default, and api_read staying GET when handed a body.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/api.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    GH_STDIN_FILE="${BATS_TEST_TMPDIR}/gh_stdin"

    # gh stub: `gh api --help` answers without the escape flag so the argument
    # list stays minimal; every other call writes its arguments one per line and
    # copies stdin to a file only when the arguments ask for --input.
    gh() {
        if [[ "$1" == "api" && "$2" == "--help" ]]; then
            return 0
        fi
        printf '%s\n' "$@" > "${GH_ARGS_FILE}"
        local arg
        for arg in "$@"; do
            [[ "${arg}" == "--input" ]] && cat > "${GH_STDIN_FILE}"
        done
        gh_stub_respond
    }
    reset_gh_stub
}

# Assert the captured gh arguments equal the given ones, one argument per line.
assert_gh_argv() {
    assert_equal "$(<"${GH_ARGS_FILE}")" "$(printf '%s\n' "$@")"
}

# =============================================================================
# Body on the wire
# =============================================================================

@test "api sends an object body on stdin with --input - and an explicit method" {
    # Fails if the body is dropped, --input - leaves the arguments, or the object is not JSON on stdin.
    run tool_api '{"endpoint": "repos/shopware/shopware/issues", "method": "POST", "body": {"title": "Release notes", "labels": ["bug"]}}'

    assert_success
    assert_gh_argv api repos/shopware/shopware/issues -X POST --input -
    assert_equal "$(jq -c . "${GH_STDIN_FILE}")" '{"title":"Release notes","labels":["bug"]}'
}

@test "api sends a JSON string body verbatim instead of encoding it again" {
    # Fails if a string body is re-encoded as a JSON string, so GitHub receives a string instead of an object.
    local body='{"query":"query { viewer { login } }","variables":{"first":3}}'
    local args
    args=$(jq -nc --arg body "${body}" '{endpoint: "graphql", method: "POST", body: $body}')

    run tool_api "${args}"

    assert_success
    assert_equal "$(<"${GH_STDIN_FILE}")" "${body}"
    assert_equal "$(jq -r '.variables.first' "${GH_STDIN_FILE}")" "3"
}

@test "api sends a GraphQL mutation and its variables on stdin with -X POST" {
    # Fails if the variables object is altered on the way to stdin or the request leaves out -X POST.
    local args
    # shellcheck disable=SC2016  # literal GraphQL variables, not shell variables
    args='{"endpoint": "graphql", "method": "POST", "body": {"query": "mutation($subject: ID!, $text: String!) { addComment(input: {subjectId: $subject, body: $text}) { clientMutationId } }", "variables": {"subject": "node-1", "text": "Looks fine"}}}'

    run tool_api "${args}"

    assert_success
    assert_gh_argv api graphql -X POST --input -
    assert_equal "$(jq -r '.query | startswith("mutation")' "${GH_STDIN_FILE}")" "true"
    assert_equal "$(jq -c '.variables' "${GH_STDIN_FILE}")" '{"subject":"node-1","text":"Looks fine"}'
}

@test "api without a body passes no --input argument" {
    # Fails if --input - is added to every call, which makes gh wait on stdin and turns a GET into a POST.
    GH_STUB_OUTPUT='{"id": 1}'

    run tool_api '{"endpoint": "repos/shopware/shopware/issues/1"}'

    assert_success
    assert_output '{"id": 1}'
    assert_gh_argv api repos/shopware/shopware/issues/1
}

# =============================================================================
# Method and result mode
# =============================================================================

@test "api with a body and no method posts and returns stderr when stdout is empty" {
    # Fails if an omitted method stays GET, or the result mode ignores the effective method and drops the stderr text.
    GH_STUB_STDERR="created"

    run tool_api '{"endpoint": "repos/shopware/shopware/issues", "body": {"title": "Release notes"}}'

    assert_success
    assert_output "created"
    assert_gh_argv api repos/shopware/shopware/issues -X POST --input -
}

@test "api with a body and an explicit GET keeps -X GET" {
    # Fails if -X is skipped for GET, because gh then turns a request with --input into a POST.
    GH_STUB_OUTPUT='{"data": {}}'

    run tool_api '{"endpoint": "graphql", "method": "GET", "body": {"query": "query { viewer { login } }"}}'

    assert_success
    assert_gh_argv api graphql -X GET --input -
}

@test "api_read keeps GET when a direct call carries a body" {
    # Fails if api_read forwards its arguments unchanged, so the omitted method defaults to POST.
    run tool_api_read '{"endpoint": "graphql", "body": {"query": "query { viewer { login } }"}}'

    assert_success
    assert_gh_argv api graphql -X GET --input -
}
