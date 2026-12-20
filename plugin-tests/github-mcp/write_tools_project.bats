#!/usr/bin/env bats
# bats file_tags=github-mcp,write-tools,project
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/project.sh"

    # Mock the project name resolution
    _gh_resolve_project_number() { printf '%s\n' "42"; }

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    GH_LOOKUP_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_lookup_args"
    gh() {
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        printf '%s\n' "$*" > "${GH_ARGS_FILE}"
        gh_stub_respond
    }
    reset_gh_stub
    expect_issue_lookup "shopware/shopware" 1
}

# ============================================================================
# project_item_add
# ============================================================================

@test "project_item_add requires number" {
    run tool_project_item_add '{"type": "issue", "project": "Board"}'
    assert_failure
    assert_output --partial "number is required"
}

@test "project_item_add requires type" {
    run tool_project_item_add '{"number": 1, "project": "Board"}'
    assert_failure
    assert_output --partial "type is required"
}

@test "project_item_add requires project name" {
    run tool_project_item_add '{"number": 1, "type": "issue"}'
    assert_failure
    assert_output --partial "project name is required"
}

@test "project_item_add rejects invalid type" {
    run tool_project_item_add '{"number": 1, "type": "commit", "project": "Board"}'
    assert_failure
    assert_output --partial "type must be"
}

@test "project_item_add adds issue to project" {
    GH_STUB_OUTPUT="Added item"
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Sprint Board"}'
    assert_success
    grep -qF "project item-add 42" "${GH_ARGS_FILE}"
    grep -qF "issues/1" "${GH_ARGS_FILE}"
}

@test "project_item_add adds PR to project without the issue lookup" {
    GH_STUB_OUTPUT="Added item"
    GH_STUB_LOOKUP_OUTPUT="true"
    run tool_project_item_add '{"number": 100, "type": "pr", "project": "Sprint Board"}'
    assert_success
    grep -qF "pull/100" "${GH_ARGS_FILE}"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "type pr ran the issue lookup"
}

@test "project_item_add shows error with available projects when not found" {
    _gh_resolve_project_number() {
        printf '%s\n' "Error: project 'Nonexistent' not found. Available projects: Board A, Board B"
        return 1
    }
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Nonexistent"}'
    assert_failure
    assert_output --partial "Available projects"
}

@test "project_item_add rejects a repo that is not owner/repo before calling GitHub" {
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Board A", "repo": "acme/app/extra"}'
    assert_failure
    assert_output --partial "repo must be in 'owner/repo' format"
    [[ ! -f "${GH_ARGS_FILE}" ]]
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]]
}

@test "project_item_add with suppress_errors returns no error text when listing projects fails" {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    GH_STUB_STDERR="HTTP 401: Bad credentials (https://api.github.com/graphql)"
    GH_STUB_EXIT=1
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Board A", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "an unknown project name lists the available projects comma-separated" {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    GH_STUB_OUTPUT='{"projects":[{"title":"Roadmap","number":1},{"title":"Sprint Board","number":2},{"title":"Backlog","number":3}]}'
    run _gh_resolve_project_number "Missing" "acme" "false"
    assert_failure
    assert_output "Error: project 'Missing' not found. Available projects: Roadmap, Sprint Board, Backlog"
}

@test "a project beyond gh's default list of 30 resolves to its number" {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    gh() { gh_stub_project_list "$@"; }
    run _gh_resolve_project_number "Project 35" "acme" "false"
    assert_success
    assert_output "35"
}

# Usage: _test_unknown_project_fails_despite_fallback <tool_fn> <args_json>
_test_unknown_project_fails_despite_fallback() {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    GH_STUB_OUTPUT='{"projects":[{"title":"Roadmap","number":1},{"title":"Sprint Board","number":2}]}'
    run "$1" "$2"
    assert_failure
    assert_output "Error: project 'Missing' not found. Available projects: Roadmap, Sprint Board"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "the issue lookup ran for an unknown project"
}

# Usage: _test_returns_fallback_when_project_list_fails <tool_fn> <args_json>
_test_returns_fallback_when_project_list_fails() {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    GH_STUB_STDERR="HTTP 401: Bad credentials (https://api.github.com/graphql)"
    GH_STUB_EXIT=1
    run "$1" "$2"
    assert_success
    assert_output "list failed"
    # the stub keeps only the last gh call, so a write after the list would replace it
    grep -qF "project list" "${GH_ARGS_FILE}" || fail "gh did not end on the project list: $(cat "${GH_ARGS_FILE}")"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "the issue lookup ran after a failed project list"
}

bats_test_function --description "project_item_add fails for an unknown project even with a fallback" -- \
    _test_unknown_project_fails_despite_fallback tool_project_item_add '{"number": 1, "type": "issue", "project": "Missing", "fallback": "masked"}'
bats_test_function --description "project_status_set fails for an unknown project even with a fallback" -- \
    _test_unknown_project_fails_despite_fallback tool_project_status_set '{"number": 1, "type": "issue", "project": "Missing", "status": "Done", "fallback": "masked"}'
bats_test_function --description "project_item_add returns the fallback when listing the projects fails" -- \
    _test_returns_fallback_when_project_list_fails tool_project_item_add '{"number": 1, "type": "issue", "project": "Board", "fallback": "list failed"}'
bats_test_function --description "project_status_set returns the fallback when listing the projects fails" -- \
    _test_returns_fallback_when_project_list_fails tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done", "fallback": "list failed"}'

# ============================================================================
# project_status_set
# ============================================================================

@test "project_status_set requires number" {
    run tool_project_status_set '{"type": "issue", "project": "Board", "status": "Done"}'
    assert_failure
    assert_output --partial "number is required"
}

@test "project_status_set requires status" {
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board"}'
    assert_failure
    assert_output --partial "status is required"
}

@test "project_status_set requires project" {
    run tool_project_status_set '{"number": 1, "type": "issue", "status": "Done"}'
    assert_failure
    assert_output --partial "project name is required"
}

@test "project_status_set rejects a repo that is not owner/repo before calling GitHub" {
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board A", "status": "Done", "repo": "acme/app/extra"}'
    assert_failure
    assert_output --partial "repo must be in 'owner/repo' format"
    [[ ! -f "${GH_ARGS_FILE}" ]]
}

@test "project_status_set sets the status by name on the issue's item in the resolved project" {
    gh() {
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        printf '%s\n' "$@" >> "${GH_ARGS_FILE}"
    }
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Sprint Board", "status": "In Progress"}'
    assert_success
    assert_equal "$(cat "${GH_ARGS_FILE}")" "$(printf '%s\n' project item-edit 42 --owner shopware --url https://github.com/shopware/shopware/issues/1 --field Status --value "In Progress")"
    assert_issue_lookup_ran
}

@test "project_status_set returns gh's item-edit error, which lists the available options" {
    GH_STUB_STDERR='option "Nope" not found on field "Status"; available options: Todo, In Progress, Done'
    GH_STUB_EXIT=1
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Nope"}'
    assert_failure
    assert_output 'option "Nope" not found on field "Status"; available options: Todo, In Progress, Done'
}

@test "project_status_set returns the fallback when item-edit fails" {
    GH_STUB_STDERR="https://github.com/shopware/shopware/issues/1 is not an item in project 42; add it first with \`gh project item-add\`"
    GH_STUB_EXIT=1
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done", "fallback": "status not set"}'
    assert_success
    assert_output "status not set"
}

# ============================================================================
# pull request numbers
# ============================================================================

@test "project_item_add with type issue refuses a pull request and points to type pr" {
    GH_STUB_LOOKUP_OUTPUT="true"
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Board"}'
    assert_failure
    assert_output "Error: number 1 is a pull request, not an issue. Use project_item_add with type 'pr'."
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command for a pull request: $(cat "${GH_ARGS_FILE}")"
}

@test "project_item_add returns the fallback when the issue lookup fails" {
    gh_stub_lookup_not_found
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Board", "fallback": "lookup skipped"}'
    assert_success
    assert_output "lookup skipped"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

@test "project_item_add prints nothing when the issue lookup fails under suppress_errors" {
    gh_stub_lookup_not_found
    run tool_project_item_add '{"number": 1, "type": "issue", "project": "Board", "suppress_errors": true}'
    assert_failure
    assert_output ""
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

@test "project_status_set with type issue refuses a pull request and points to type pr" {
    GH_STUB_LOOKUP_OUTPUT="true"
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done"}'
    assert_failure
    assert_output "Error: number 1 is a pull request, not an issue. Use project_status_set with type 'pr'."
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command for a pull request: $(cat "${GH_ARGS_FILE}")"
}

@test "project_status_set returns the fallback when the issue lookup fails" {
    gh_stub_lookup_not_found
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done", "fallback": "lookup skipped"}'
    assert_success
    assert_output "lookup skipped"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

@test "project_status_set prints nothing when the issue lookup fails under suppress_errors" {
    gh_stub_lookup_not_found
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done", "suppress_errors": true}'
    assert_failure
    assert_output ""
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran a project command after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

@test "project_status_set with type pr sets the status on the pull request's item without the issue lookup" {
    GH_STUB_LOOKUP_OUTPUT="true"
    gh() {
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        printf '%s\n' "$@" >> "${GH_ARGS_FILE}"
    }
    run tool_project_status_set '{"number": 1, "type": "pr", "project": "Board", "status": "Done", "repo": "acme/app"}'
    assert_success
    assert_equal "$(cat "${GH_ARGS_FILE}")" "$(printf '%s\n' project item-edit 42 --owner acme --url https://github.com/acme/app/pull/1 --field Status --value Done)"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "type pr ran the issue lookup"
}
