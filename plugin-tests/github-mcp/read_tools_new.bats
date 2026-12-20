#!/usr/bin/env bats
# bats file_tags=github-mcp,read-tools
# Tests for new read tools: label_list, project_list, project_view
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/label.sh"
    source "${GH_LIB_DIR}/project.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"

    gh() {
        printf '%s\n' "$@" > "${GH_ARGS_FILE}"
        gh_stub_respond
    }
    reset_gh_stub
}

# ============================================================================
# label_list
# ============================================================================

@test "label_list returns labels in JSON format" {
    GH_STUB_OUTPUT='[{"name":"bug","description":"Bug report","color":"d73a4a"}]'
    run tool_label_list '{"repo": "shopware/shopware"}'
    assert_success
    assert_output --partial "bug"
}

@test "label_list uses default repo when repo omitted" {
    GH_STUB_OUTPUT='[{"name":"bug"}]'
    run tool_label_list '{}'
    assert_success
}

@test "label_list passes filter to --search" {
    GH_STUB_OUTPUT='[{"name":"bug"}]'
    run tool_label_list '{"filter": "bug"}'
    assert_success
    run grep -x -- '--search' "${GH_ARGS_FILE}"
    assert_success
    run grep -x -- 'bug' "${GH_ARGS_FILE}"
    assert_success
}

# ============================================================================
# project_list
# ============================================================================

@test "project_list returns projects" {
    GH_STUB_OUTPUT='{"projects":[{"number":1,"title":"Sprint Board"}]}'
    run tool_project_list '{"owner": "shopware"}'
    assert_success
    assert_output --partial "Sprint Board"
}

@test "project_list derives owner from default repo" {
    GH_STUB_OUTPUT='{"projects":[]}'
    run tool_project_list '{}'
    assert_success
}

@test "project_list returns projects beyond gh's default list of 30" {
    gh() { gh_stub_project_list "$@"; }
    run tool_project_list '{"owner": "shopware", "jq_filter": ".projects | length"}'
    assert_success
    assert_output "35"
}

# ============================================================================
# project_view
# ============================================================================

@test "project_view requires number" {
    run tool_project_view '{}'
    assert_failure
    assert_output --partial "number is required"
}

@test "project_view returns project details" {
    GH_STUB_OUTPUT='{"number":1,"title":"Sprint Board","fields":{"nodes":[]}}'
    run tool_project_view '{"number": 1, "owner": "shopware"}'
    assert_success
    assert_output --partial "Sprint Board"
}

# ============================================================================
# jq_filter application
# ============================================================================

@test "label_list applies jq_filter as a jq transform, not a grep pattern" {
    GH_STUB_OUTPUT='[{"name":"bug","description":"Bug report","color":"d73a4a"},{"name":"docs","description":"Documentation","color":"0000ff"}]'
    run tool_label_list '{"repo": "shopware/shopware", "jq_filter": "[.[].name]"}'
    assert_success
    assert_output "$(printf '[\n  "bug",\n  "docs"\n]')"
}

@test "project_list applies jq_filter as a jq transform, not a grep pattern" {
    GH_STUB_OUTPUT='{"projects":[{"number":1,"title":"Sprint Board"},{"number":2,"title":"Backlog"}]}'
    run tool_project_list '{"owner": "shopware", "jq_filter": "[.projects[].title]"}'
    assert_success
    assert_output "$(printf '[\n  "Sprint Board",\n  "Backlog"\n]')"
}

@test "project_view applies jq_filter as a jq transform, not a grep pattern" {
    GH_STUB_OUTPUT='{"number":1,"title":"Sprint Board","fields":{"nodes":[]}}'
    run tool_project_view '{"number": 1, "owner": "shopware", "jq_filter": ".title"}'
    assert_success
    assert_output '"Sprint Board"'
}
