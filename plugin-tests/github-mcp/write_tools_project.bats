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

    # Mock resolution helpers
    _gh_resolve_project_number() { printf '%s\n' "42"; }
    _gh_resolve_status_option() { printf 'FIELD_123\tOPTION_456'; }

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

@test "an unknown status lists the available options comma-separated" {
    source "${GH_LIB_DIR}/project.sh"  # the real resolver instead of setup's mock
    GH_STUB_OUTPUT='{"fields":[{"id":"FIELD_1","name":"Status","type":"ProjectV2SingleSelectField","options":[{"id":"o1","name":"In Progress"},{"id":"o2","name":"Done"},{"id":"o3","name":"Won'"'"'t Do"}]}]}'
    run _gh_resolve_status_option 42 "acme" "Missing" "false"
    assert_failure
    assert_output "Error: status 'Missing' not found in project 42. Available options: In Progress, Done, Won't Do"
}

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

@test "project_status_set calls item-edit with resolved IDs" {
    # Mock item-list to return an item matching the URL
    gh() {
        if [[ "$*" == *"item-list"* ]]; then
            printf '%s\n' '{"items":[{"id":"PVTI_abc","content":{"url":"https://github.com/shopware/shopware/issues/1"}}]}'
            return 0
        fi
        printf '%s\n' "$*" > "${GH_ARGS_FILE}"
        return 0
    }
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Sprint Board", "status": "In Progress"}'
    assert_success
    grep -qF "item-edit" "${GH_ARGS_FILE}"
    grep -qF "FIELD_123" "${GH_ARGS_FILE}"
    grep -qF "OPTION_456" "${GH_ARGS_FILE}"
    grep -qF "PVTI_abc" "${GH_ARGS_FILE}"
}

@test "project_status_set shows error with available options when status not found" {
    _gh_resolve_status_option() {
        printf '%s\n' "Error: status 'Nope' not found. Available options: Todo, Done"
        return 1
    }
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Nope"}'
    assert_failure
    assert_output --partial "Available options"
}

@test "project_status_set fails when item not in project" {
    gh() {
        if [[ "$*" == *"item-list"* ]]; then
            printf '%s\n' '{"items":[]}'
            return 0
        fi
        return 0
    }
    run tool_project_status_set '{"number": 999, "type": "issue", "project": "Board", "status": "Done"}'
    assert_failure
    assert_output --partial "not found in project"
}

@test "project_status_set returns gh's error when item-list fails" {
    gh() {
        if [[ "$*" == *"item-list"* ]]; then
            printf '%s\n' "HTTP 401: Bad credentials" >&2
            return 1
        fi
        return 0
    }
    run tool_project_status_set '{"number": 1, "type": "issue", "project": "Board", "status": "Done"}'
    assert_failure
    assert_output --partial "could not list project items: HTTP 401"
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

@test "project_status_set with type pr edits the pull request item without the issue lookup" {
    GH_STUB_LOOKUP_OUTPUT="true"
    gh() {
        gh_stub_issue_lookup "$@" && return "${GH_STUB_LOOKUP_EXIT}"
        if [[ "$*" == *"item-list"* ]]; then
            printf '%s\n' '{"items":[{"id":"PVTI_pr","content":{"url":"https://github.com/shopware/shopware/pull/1"}}]}'
            return 0
        fi
        printf '%s\n' "$@" > "${GH_ARGS_FILE}"
        return 0
    }
    run tool_project_status_set '{"number": 1, "type": "pr", "project": "Board", "status": "Done"}'
    assert_success
    assert_equal "$(cat "${GH_ARGS_FILE}")" "$(printf '%s\n' project item-edit --id PVTI_pr --field-id FIELD_123 --project-id 42 --single-select-option-id OPTION_456)"
    [[ ! -f "${GH_LOOKUP_ARGS_FILE}" ]] || fail "type pr ran the issue lookup"
}
