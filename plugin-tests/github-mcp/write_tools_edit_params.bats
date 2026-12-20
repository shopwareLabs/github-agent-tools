#!/usr/bin/env bats
# bats file_tags=github-mcp,write-tools,edit-params
# Parameterized tests for label_add/remove and assignee_add/remove.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/label.sh"
    source "${GH_LIB_DIR}/assignee_write.sh"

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

# Parameterized test helpers
_test_requires_number() {
    run "$1" '{"type": "pr", "'"$2"'": ["val"]}'
    assert_failure
    assert_output --partial "number is required"
}

_test_requires_type() {
    run "$1" '{"number": 1, "'"$2"'": ["val"]}'
    assert_failure
    assert_output --partial "type is required"
}

_test_requires_values() {
    run "$1" '{"number": 1, "type": "pr"}'
    assert_failure
    assert_output --partial "$2"
}

_test_routes_to_pr() {
    GH_STUB_OUTPUT=""
    GH_STUB_LOOKUP_OUTPUT="true"
    run "$1" '{"number": 1, "type": "pr", "'"$2"'": ["val1"]}'
    assert_success
    grep -qF "pr edit 1" "${GH_ARGS_FILE}"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "type pr ran the issue lookup"
}

_test_routes_to_issue() {
    GH_STUB_OUTPUT=""
    run "$1" '{"number": 1, "type": "issue", "'"$2"'": ["val1"]}'
    assert_success
    grep -qF "issue edit 1" "${GH_ARGS_FILE}"
}

_test_refuses_pull_request_as_issue() {
    GH_STUB_LOOKUP_OUTPUT="true"
    run "$1" '{"number": 1, "type": "issue", "'"$3"'": ["val1"]}'
    assert_failure
    assert_output "Error: number 1 is a pull request, not an issue. Use $2 with type 'pr'."
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the edit on a pull request: $(cat "${GH_ARGS_FILE}")"
}

_test_returns_fallback_when_lookup_fails() {
    gh_stub_lookup_not_found
    run "$1" '{"number": 1, "type": "issue", "'"$2"'": ["val1"], "fallback": "lookup skipped"}'
    assert_success
    assert_output "lookup skipped"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the edit after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

_test_prints_nothing_when_lookup_fails_suppressed() {
    gh_stub_lookup_not_found
    run "$1" '{"number": 1, "type": "issue", "'"$2"'": ["val1"], "suppress_errors": true}'
    assert_failure
    assert_output ""
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the edit after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

_test_rejects_invalid_type() {
    run "$1" '{"number": 1, "type": "commit", "'"$2"'": ["val1"]}'
    assert_failure
    assert_output --partial "type must be"
}

# --- label_add ---
bats_test_function --description "label_add requires number" -- _test_requires_number tool_label_add labels
bats_test_function --description "label_add requires type" -- _test_requires_type tool_label_add labels
bats_test_function --description "label_add requires labels array" -- _test_requires_values tool_label_add "labels"
bats_test_function --description "label_add routes to gh pr edit without the issue lookup" -- _test_routes_to_pr tool_label_add labels
bats_test_function --description "label_add routes to gh issue edit" -- _test_routes_to_issue tool_label_add labels
bats_test_function --description "label_add rejects invalid type" -- _test_rejects_invalid_type tool_label_add labels

# --- label_remove ---
bats_test_function --description "label_remove requires number" -- _test_requires_number tool_label_remove labels
bats_test_function --description "label_remove routes to gh pr edit without the issue lookup" -- _test_routes_to_pr tool_label_remove labels
bats_test_function --description "label_remove routes to gh issue edit" -- _test_routes_to_issue tool_label_remove labels

# --- assignee_add ---
bats_test_function --description "assignee_add requires number" -- _test_requires_number tool_assignee_add assignees
bats_test_function --description "assignee_add requires type" -- _test_requires_type tool_assignee_add assignees
bats_test_function --description "assignee_add requires assignees array" -- _test_requires_values tool_assignee_add "assignees"
bats_test_function --description "assignee_add routes to gh pr edit without the issue lookup" -- _test_routes_to_pr tool_assignee_add assignees
bats_test_function --description "assignee_add routes to gh issue edit" -- _test_routes_to_issue tool_assignee_add assignees
bats_test_function --description "assignee_add rejects invalid type" -- _test_rejects_invalid_type tool_assignee_add assignees

# --- assignee_remove ---
bats_test_function --description "assignee_remove requires number" -- _test_requires_number tool_assignee_remove assignees
bats_test_function --description "assignee_remove routes to gh pr edit without the issue lookup" -- _test_routes_to_pr tool_assignee_remove assignees
bats_test_function --description "assignee_remove routes to gh issue edit" -- _test_routes_to_issue tool_assignee_remove assignees

# --- issue type refuses a pull request number ---
bats_test_function --description "label_add with type issue refuses a pull request and points to type pr" -- _test_refuses_pull_request_as_issue tool_label_add label_add labels
bats_test_function --description "label_remove with type issue refuses a pull request and points to type pr" -- _test_refuses_pull_request_as_issue tool_label_remove label_remove labels
bats_test_function --description "assignee_add with type issue refuses a pull request and points to type pr" -- _test_refuses_pull_request_as_issue tool_assignee_add assignee_add assignees
bats_test_function --description "assignee_remove with type issue refuses a pull request and points to type pr" -- _test_refuses_pull_request_as_issue tool_assignee_remove assignee_remove assignees

# --- failed lookup ---
bats_test_function --description "label_add returns the fallback when the issue lookup fails" -- _test_returns_fallback_when_lookup_fails tool_label_add labels
bats_test_function --description "label_remove returns the fallback when the issue lookup fails" -- _test_returns_fallback_when_lookup_fails tool_label_remove labels
bats_test_function --description "assignee_add returns the fallback when the issue lookup fails" -- _test_returns_fallback_when_lookup_fails tool_assignee_add assignees
bats_test_function --description "assignee_remove returns the fallback when the issue lookup fails" -- _test_returns_fallback_when_lookup_fails tool_assignee_remove assignees

bats_test_function --description "label_add prints nothing when the issue lookup fails under suppress_errors" -- _test_prints_nothing_when_lookup_fails_suppressed tool_label_add labels
bats_test_function --description "label_remove prints nothing when the issue lookup fails under suppress_errors" -- _test_prints_nothing_when_lookup_fails_suppressed tool_label_remove labels
bats_test_function --description "assignee_add prints nothing when the issue lookup fails under suppress_errors" -- _test_prints_nothing_when_lookup_fails_suppressed tool_assignee_add assignees
bats_test_function --description "assignee_remove prints nothing when the issue lookup fails under suppress_errors" -- _test_prints_nothing_when_lookup_fails_suppressed tool_assignee_remove assignees
