#!/usr/bin/env bats
# bats file_tags=github-mcp,write-tools,issue
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/issue_write.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    GH_LOOKUP_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_lookup_args"
    gh() {
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        printf '%s\n' "$*" > "${GH_ARGS_FILE}"
        gh_stub_respond
    }
    reset_gh_stub
    expect_issue_lookup "shopware/shopware" 42
}

# Helper to check gh was called with expected args
assert_gh_args_contain() {
    local expected="$1"
    [[ -f "${GH_ARGS_FILE}" ]] || fail "gh was not called"
    grep -qF -- "${expected}" "${GH_ARGS_FILE}" || fail "Expected gh args to contain '${expected}', got: $(cat "${GH_ARGS_FILE}")"
}

# ============================================================================
# issue_create
# ============================================================================

@test "issue_create requires title" {
    run tool_issue_create '{"body": "desc"}'
    assert_failure
    assert_output --partial "title is required"
}

@test "issue_create with minimal params" {
    GH_STUB_OUTPUT="https://github.com/shopware/shopware/issues/42"
    run tool_issue_create '{"title": "Something is broken"}'
    assert_success
    assert_output --partial "issues/42"
    assert_gh_args_contain "issue create"
    assert_gh_args_contain "--title"
}

@test "issue_create with labels array" {
    GH_STUB_OUTPUT="https://github.com/shopware/shopware/issues/43"
    run tool_issue_create '{"title": "labeled issue", "labels": ["bug", "priority:high"]}'
    assert_success
    assert_gh_args_contain "--label bug"
    assert_gh_args_contain "--label priority:high"
}

@test "issue_create with assignees" {
    GH_STUB_OUTPUT="https://github.com/shopware/shopware/issues/44"
    run tool_issue_create '{"title": "assigned issue", "assignees": ["user1", "user2"]}'
    assert_success
    assert_gh_args_contain "--assignee user1"
    assert_gh_args_contain "--assignee user2"
}

@test "issue_create with project" {
    GH_STUB_OUTPUT="https://github.com/shopware/shopware/issues/45"
    run tool_issue_create '{"title": "project issue", "project": "Shopware Backlog"}'
    assert_success
    assert_gh_args_contain "--project"
}

# ============================================================================
# issue_edit
# ============================================================================

@test "issue_edit requires number" {
    run tool_issue_edit '{"title": "new title"}'
    assert_failure
    assert_output --partial "number is required"
}

@test "issue_edit updates title" {
    GH_STUB_OUTPUT=""
    run tool_issue_edit '{"number": 42, "title": "updated title"}'
    assert_success
    assert_gh_args_contain "issue edit 42"
    assert_gh_args_contain "--title"
}

@test "issue_edit with labels adds --add-label" {
    GH_STUB_OUTPUT=""
    run tool_issue_edit '{"number": 42, "labels": ["wontfix"]}'
    assert_success
    assert_gh_args_contain "--add-label wontfix"
}

# ============================================================================
# issue_close
# ============================================================================

@test "issue_close requires number" {
    run tool_issue_close '{}'
    assert_failure
    assert_output --partial "number is required"
}

@test "issue_close with reason completed" {
    GH_STUB_OUTPUT=""
    run tool_issue_close '{"number": 42, "reason": "completed"}'
    assert_success
    assert_gh_args_contain "issue close 42"
    assert_gh_args_contain "--reason completed"
}

@test "issue_close with reason not_planned passes gh's spaced form" {
    GH_STUB_OUTPUT=""
    run tool_issue_close '{"number": 42, "reason": "not_planned"}'
    assert_success
    assert_gh_args_contain "--reason not planned"
}

@test "issue_close with reason duplicate" {
    GH_STUB_OUTPUT=""
    run tool_issue_close '{"number": 42, "reason": "duplicate"}'
    assert_success
    assert_gh_args_contain "issue close 42"
    assert_gh_args_contain "--reason duplicate"
}

@test "issue_close with comment" {
    GH_STUB_OUTPUT=""
    run tool_issue_close '{"number": 42, "comment": "Closing: fixed in #50"}'
    assert_success
    assert_gh_args_contain "issue close 42"
    assert_gh_args_contain "--comment"
}

# ============================================================================
# issue_reopen
# ============================================================================

@test "issue_reopen requires number" {
    run tool_issue_reopen '{}'
    assert_failure
    assert_output --partial "number is required"
}

@test "issue_reopen reopens issue" {
    GH_STUB_OUTPUT=""
    run tool_issue_reopen '{"number": 42}'
    assert_success
    assert_gh_args_contain "issue reopen 42"
}

# ============================================================================
# issue_comment
# ============================================================================

@test "issue_comment requires number" {
    run tool_issue_comment '{"body": "hello"}'
    assert_failure
    assert_output --partial "number is required"
}

@test "issue_comment requires body" {
    run tool_issue_comment '{"number": 42}'
    assert_failure
    assert_output --partial "body is required"
}

@test "issue_comment posts comment" {
    GH_STUB_OUTPUT="https://github.com/shopware/shopware/issues/42#issuecomment-999"
    run tool_issue_comment '{"number": 42, "body": "Thank you for the report!"}'
    assert_success
    assert_gh_args_contain "issue comment 42"
    assert_gh_args_contain "--body"
}

# ============================================================================
# pull request numbers
# ============================================================================

# Usage: _test_refuses_pull_request <tool_fn> <args_json> <remedy>
_test_refuses_pull_request() {
    GH_STUB_LOOKUP_OUTPUT="true"
    run "$1" "$2"
    assert_failure
    assert_output "Error: number 42 is a pull request, not an issue. $3"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write on a pull request: $(cat "${GH_ARGS_FILE}")"
}

# Usage: _test_returns_fallback_when_lookup_fails <tool_fn> <args_json>
_test_returns_fallback_when_lookup_fails() {
    gh_stub_lookup_not_found
    run "$1" "$2"
    assert_success
    assert_output "lookup skipped"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

# Usage: _test_prints_nothing_when_lookup_fails_suppressed <tool_fn> <args_json>
_test_prints_nothing_when_lookup_fails_suppressed() {
    gh_stub_lookup_not_found
    run "$1" "$2"
    assert_failure
    assert_output ""
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write after a failed lookup: $(cat "${GH_ARGS_FILE}")"
}

# The lookup succeeds and gh's write itself fails: the fallback is the only output.
# Usage: _test_returns_fallback_when_write_fails <tool_fn> <args_json> <gh_subcommand> <expected>
_test_returns_fallback_when_write_fails() {
    GH_STUB_EXIT=1
    GH_STUB_STDERR="gh: write failed"
    run "$1" "$2"
    assert_success
    assert_equal "${output}" "$4"
    assert_issue_lookup_ran
    assert_gh_args_contain "$3"
}

bats_test_function --description "issue_edit refuses a pull request number and points to pr_edit" -- \
    _test_refuses_pull_request tool_issue_edit '{"number": 42, "title": "t"}' "Use pr_edit."
bats_test_function --description "issue_close refuses a pull request number and points to pr_close" -- \
    _test_refuses_pull_request tool_issue_close '{"number": 42, "comment": "done"}' "Use pr_close."
bats_test_function --description "issue_reopen refuses a pull request number and points to pr_reopen" -- \
    _test_refuses_pull_request tool_issue_reopen '{"number": 42}' "Use pr_reopen."
bats_test_function --description "issue_comment refuses a pull request number and points to pr_comment" -- \
    _test_refuses_pull_request tool_issue_comment '{"number": 42, "body": "b"}' "Use pr_comment."

bats_test_function --description "issue_edit returns the fallback when the lookup fails" -- \
    _test_returns_fallback_when_lookup_fails tool_issue_edit '{"number": 42, "title": "t", "fallback": "lookup skipped"}'
bats_test_function --description "issue_close returns the fallback when the lookup fails" -- \
    _test_returns_fallback_when_lookup_fails tool_issue_close '{"number": 42, "fallback": "lookup skipped"}'
bats_test_function --description "issue_reopen returns the fallback when the lookup fails" -- \
    _test_returns_fallback_when_lookup_fails tool_issue_reopen '{"number": 42, "fallback": "lookup skipped"}'
bats_test_function --description "issue_comment returns the fallback when the lookup fails" -- \
    _test_returns_fallback_when_lookup_fails tool_issue_comment '{"number": 42, "body": "b", "fallback": "lookup skipped"}'

bats_test_function --description "issue_edit prints nothing when the lookup fails under suppress_errors" -- \
    _test_prints_nothing_when_lookup_fails_suppressed tool_issue_edit '{"number": 42, "title": "t", "suppress_errors": true}'
bats_test_function --description "issue_close prints nothing when the lookup fails under suppress_errors" -- \
    _test_prints_nothing_when_lookup_fails_suppressed tool_issue_close '{"number": 42, "suppress_errors": true}'
bats_test_function --description "issue_reopen prints nothing when the lookup fails under suppress_errors" -- \
    _test_prints_nothing_when_lookup_fails_suppressed tool_issue_reopen '{"number": 42, "suppress_errors": true}'
bats_test_function --description "issue_comment prints nothing when the lookup fails under suppress_errors" -- \
    _test_prints_nothing_when_lookup_fails_suppressed tool_issue_comment '{"number": 42, "body": "b", "suppress_errors": true}'

bats_test_function --description "issue_edit returns empty success when the write fails with an empty fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_edit '{"number": 42, "title": "t", "fallback": ""}' "issue edit 42" ""
bats_test_function --description "issue_edit returns -n as text when the write fails with a -n fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_edit '{"number": 42, "title": "t", "fallback": "-n"}' "issue edit 42" "-n"
bats_test_function --description "issue_close returns empty success when the write fails with an empty fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_close '{"number": 42, "fallback": ""}' "issue close 42" ""
bats_test_function --description "issue_close returns -n as text when the write fails with a -n fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_close '{"number": 42, "fallback": "-n"}' "issue close 42" "-n"
bats_test_function --description "issue_reopen returns empty success when the write fails with an empty fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_reopen '{"number": 42, "fallback": ""}' "issue reopen 42" ""
bats_test_function --description "issue_reopen returns -n as text when the write fails with a -n fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_reopen '{"number": 42, "fallback": "-n"}' "issue reopen 42" "-n"
bats_test_function --description "issue_comment returns empty success when the write fails with an empty fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_comment '{"number": 42, "body": "b", "fallback": ""}' "issue comment 42" ""
bats_test_function --description "issue_comment returns -n as text when the write fails with a -n fallback" -- \
    _test_returns_fallback_when_write_fails tool_issue_comment '{"number": 42, "body": "b", "fallback": "-n"}' "issue comment 42" "-n"

@test "issue_close does not write when the lookup fails and shows gh's error" {
    gh_stub_lookup_not_found
    run tool_issue_close '{"number": 42}'
    assert_failure
    assert_output --partial '"message":"Not Found"'
    assert_output --partial "gh: Not Found (HTTP 404)"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write after a failed lookup"
}

@test "issue_close returns the fallback, not nothing, when the lookup fails with suppress_errors set" {
    gh_stub_lookup_not_found
    run tool_issue_close '{"number": 42, "fallback": "lookup skipped", "suppress_errors": true}'
    assert_success
    assert_output "lookup skipped"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write after a failed lookup"
}

@test "issue_close returns empty success without writing when the lookup fails with an empty fallback" {
    gh_stub_lookup_not_found

    run tool_issue_close '{"number":42,"fallback":""}'

    assert_success
    assert_output ""
    assert_issue_lookup_ran
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write after a failed lookup"
}

@test "issue_close refuses a pull request even with fallback and suppress_errors set" {
    GH_STUB_LOOKUP_OUTPUT="true"
    run tool_issue_close '{"number": 42, "fallback": "ignored", "suppress_errors": true}'
    assert_failure
    assert_output --partial "pull request"
    [[ ! -f "${GH_ARGS_FILE}" ]] || fail "gh ran the write on a pull request"
}

@test "issue_comment ignores a pull request of the same number in the default repo" {
    expect_issue_lookup "acme/widgets" 7
    gh() {
        if [[ "$1" == "api" && "$2" == "repos/shopware/shopware/issues/7" ]]; then
            printf '%s\n' "true"
            return 0
        fi
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        printf '%s\n' "$*" > "${GH_ARGS_FILE}"
        gh_stub_respond
    }
    GH_STUB_OUTPUT="https://github.com/acme/widgets/issues/7#issuecomment-1001"
    run tool_issue_comment '{"number": 7, "body": "b", "repo": "acme/widgets"}'
    assert_success
    assert_output "${GH_STUB_OUTPUT}"
    assert_issue_lookup_ran
    assert_gh_args_contain "issue comment 7"
    assert_gh_args_contain "--repo acme/widgets"
}

@test "issue_close lets gh fill the owner and repo placeholders when no repo is known" {
    GH_DEFAULT_REPO=""
    expect_issue_lookup '{owner}/{repo}' 42
    GH_STUB_OUTPUT=""
    run tool_issue_close '{"number": 42}'
    assert_success
    assert_issue_lookup_ran
}
