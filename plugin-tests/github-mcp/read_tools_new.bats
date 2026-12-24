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
    GH_VIEW_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_project_view_args"
    GH_FIELD_LIST_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_project_field_list_args"
    GH_PROJECT_VIEW_OUTPUT='{"number":1,"title":"Sprint Board","fields":{"totalCount":2}}'
    GH_PROJECT_FIELDS_OUTPUT='{"fields":[{"id":"PVTF_title","name":"Title","type":"ProjectV2Field"},{"id":"PVTSSF_status","name":"Status","type":"ProjectV2SingleSelectField","options":[{"id":"todo","name":"Todo"},{"id":"done","name":"Done"}]}],"totalCount":2}'
    GH_FIELD_LIST_EXIT=0
    GH_FIELD_LIST_STDERR='gh: HTTP 502 (https://api.github.com/graphql)'

    gh() {
        case "$1 $2" in
            "project view")
                printf '%s\n' "$@" > "${GH_VIEW_ARGS_FILE}"
                GH_STUB_OUTPUT="${GH_PROJECT_VIEW_OUTPUT}" gh_stub_respond
                ;;
            "project field-list")
                printf '%s\n' "$@" > "${GH_FIELD_LIST_ARGS_FILE}"
                if [[ "${GH_FIELD_LIST_EXIT}" -ne 0 ]]; then
                    printf '%s\n' "${GH_FIELD_LIST_STDERR}" >&2
                    return "${GH_FIELD_LIST_EXIT}"
                fi
                stub_project_field_list "$@"
                ;;
            *)
                printf '%s\n' "$@" > "${GH_ARGS_FILE}"
                gh_stub_respond
                ;;
        esac
    }
    reset_gh_stub
}

stub_project_field_list() {
    local limit=30
    shift 3
    while (($#)); do
        case "$1" in
            --limit | -L) limit="$2"; shift ;;
            *) ;;
        esac
        shift
    done
    jq -c --argjson limit "${limit}" '.fields |= .[:$limit]' <<< "${GH_PROJECT_FIELDS_OUTPUT}"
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

@test "project_view preserves project details and replaces the field count with definitions" {
    run tool_project_view '{"number": 1, "owner": "shopwareLabs"}'
    assert_success
    run jq -c '[.number, .title, (.fields[] | {id, name, type})]' <<< "${output}"
    assert_success
    assert_output '[1,"Sprint Board",{"id":"PVTF_title","name":"Title","type":"ProjectV2Field"},{"id":"PVTSSF_status","name":"Status","type":"ProjectV2SingleSelectField"}]'

    run cat "${GH_VIEW_ARGS_FILE}"
    assert_success
    assert_output --regexp $'(^|\n)--owner\nshopwareLabs(\n|$)'
    run cat "${GH_FIELD_LIST_ARGS_FILE}"
    assert_success
    assert_output --regexp $'(^|\n)--owner\nshopwareLabs(\n|$)'
}

@test "project_view requests up to 100 fields" {
    GH_PROJECT_VIEW_OUTPUT='{"number":1,"title":"Sprint Board","fields":{"totalCount":35}}'
    GH_PROJECT_FIELDS_OUTPUT=$(jq -nc '{fields: [range(1; 36) | {id: "PVTF_\(.)", name: "Field \(.)", type: "ProjectV2Field"}], totalCount: 35}')

    run tool_project_view '{"number": 1, "owner": "shopware", "jq_filter": ".fields[34].name"}'
    assert_success
    assert_output '"Field 35"'

    run cat "${GH_FIELD_LIST_ARGS_FILE}"
    assert_success
    assert_line --index 2 '1'
    assert_output --regexp $'(^|\n)--limit\n100(\n|$)'
}

@test "project_view passes the default repo owner to both commands" {
    run tool_project_view '{"number": 1}'
    assert_success

    run cat "${GH_VIEW_ARGS_FILE}"
    assert_success
    assert_output --regexp $'(^|\n)--owner\nshopware(\n|$)'
    run cat "${GH_FIELD_LIST_ARGS_FILE}"
    assert_success
    assert_output --regexp $'(^|\n)--owner\nshopware(\n|$)'
}

@test "project_view returns fallback on field-list failure even when errors are suppressed" {
    GH_FIELD_LIST_EXIT=1

    run tool_project_view '{"number": 1, "fallback": "Fields unavailable", "suppress_errors": true}'
    assert_success
    assert_output 'Fields unavailable'
}

@test "project_view suppresses field-list error output but still fails" {
    GH_FIELD_LIST_EXIT=1

    run tool_project_view '{"number": 1, "suppress_errors": true}'
    assert_failure 1
    assert_output ''
}

@test "project_view returns the field-list error and exit status" {
    GH_FIELD_LIST_EXIT=1
    GH_FIELD_LIST_STDERR='gh: HTTP 502 (https://api.github.com/graphql)'

    run tool_project_view '{"number": 1}'
    assert_failure 1
    assert_output 'gh: HTTP 502 (https://api.github.com/graphql)'
}

@test "project_view returns fallback without listing fields when the view fails" {
    GH_PROJECT_VIEW_OUTPUT=''
    GH_STUB_STDERR='GraphQL: Could not resolve to a ProjectV2 with the number 1. (organization.projectV2)'
    GH_STUB_EXIT=1

    run tool_project_view '{"number": 1, "fallback": "Project unavailable"}'
    assert_success
    assert_output 'Project unavailable'
    [[ ! -e "${GH_FIELD_LIST_ARGS_FILE}" ]]
}

@test "project_view returns the view error and exit status without a fallback" {
    GH_PROJECT_VIEW_OUTPUT=''
    GH_STUB_STDERR='To get started with GitHub CLI, please run:  gh auth login'
    GH_STUB_EXIT=4

    run tool_project_view '{"number": 1}'
    assert_failure 4
    assert_output 'To get started with GitHub CLI, please run:  gh auth login'
    [[ ! -e "${GH_FIELD_LIST_ARGS_FILE}" ]]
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

@test "project_view applies jq_filter to the merged Status options" {
    run tool_project_view '{"number": 1, "jq_filter": ".fields[] | select(.name == \"Status\") | .options[].name"}'
    assert_success
    assert_output $'"Todo"\n"Done"'
}
