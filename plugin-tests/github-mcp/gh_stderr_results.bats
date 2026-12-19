#!/usr/bin/env bats
# bats file_tags=github-mcp,mcp-tools,stderr
# How the tools build their result from gh's stdout and stderr: a successful
# read keeps stderr out, a successful write falls back to stderr when stdout
# is empty, and a failure keeps both.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

# gh prints a notice like this on stderr after commands it expects an agent to
# poll, even when the command succeeds.
HINT=$'hint: to follow this pull request, use this instead of polling:\n  gh event listen --repo shopware/shopware --pr 1'

TYPES_JSON='[{"id":125714,"name":"Bug"}]'
FIELDS_JSON='[{"id":8851,"name":"Points","data_type":"number"}]'
PROJECTS_JSON='{"projects":[{"number":42,"title":"Board"}]}'
PROJECT_FIELDS_JSON='{"fields":[{"id":"FIELD_1","name":"Status","type":"ProjectV2SingleSelectField","options":[{"id":"OPT_1","name":"Done"}]}]}'
PROJECT_ITEMS_JSON='{"items":[{"id":"PVTI_1","content":{"url":"https://github.com/shopware/shopware/issues/1"}}]}'
COMMIT_ID="0123456789abcdef0123456789abcdef01234567"

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    MCP_CALL_TMPDIR="${BATS_TEST_TMPDIR}"

    local lib
    for lib in "${GH_LIB_DIR}"/*.sh; do
        # shellcheck source=/dev/null
        source "${lib}"
    done

    GH_STDIN_FILE="${BATS_TEST_TMPDIR}/gh_stdin"

    # Lookups a write tool makes before its write get their fixture on stdout;
    # every call, lookup or not, prints GH_STUB_STDERR on stderr the way gh
    # prints its notices.
    gh() {
        case "$*" in
            "api --help") return 0 ;;
            *"issue(number: \$number)"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "I_node"
                return 0 ;;
            *orgs/*/issue-types*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${TYPES_JSON}"
                return 0 ;;
            *orgs/*/issue-fields*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${FIELDS_JSON}"
                return 0 ;;
            "project list"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${PROJECTS_JSON}"
                return 0 ;;
            "project field-list"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${PROJECT_FIELDS_JSON}"
                return 0 ;;
            "project item-list"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${PROJECT_ITEMS_JSON}"
                return 0 ;;
            *"--input -"*) cat > "${GH_STDIN_FILE}" ;;
        esac
        gh_stub_respond
    }
    reset_gh_stub
}

# =============================================================================
# Read tools: a successful result is stdout alone
# =============================================================================

# Usage: assert_read_leaves_out_stderr <tool_fn> <args_json> <gh_stdout> <expected_result>
assert_read_leaves_out_stderr() {
    local fn="$1" args="$2" expected="$4"
    GH_STUB_OUTPUT="$3"
    GH_STUB_STDERR="${HINT}"
    run "${fn}" "${args}"
    assert_success
    assert_output "${expected}"
}

_read_pr_view()            { assert_read_leaves_out_stderr tool_pr_view '{"number":1,"fields":"title","jq_filter":".title"}' '{"title":"t"}' '"t"'; }
_read_pr_diff()            { assert_read_leaves_out_stderr tool_pr_diff '{"number":1}' 'diff text' 'diff text'; }
_read_pr_list()            { assert_read_leaves_out_stderr tool_pr_list '{}' '[]' '[]'; }
_read_pr_checks()          { assert_read_leaves_out_stderr tool_pr_checks '{"number":1}' '[]' '[]'; }
_read_pr_comments()        { assert_read_leaves_out_stderr tool_pr_comments '{"number":1}' '[]' '[]'; }
_read_pr_reviews()         { assert_read_leaves_out_stderr tool_pr_reviews '{"number":1}' '[]' '[]'; }
_read_pr_files()           { assert_read_leaves_out_stderr tool_pr_files '{"number":1}' '[]' '[]'; }
_read_pr_commits()         { assert_read_leaves_out_stderr tool_pr_commits '{"number":1}' '[]' '[]'; }
_read_issue_view()         { assert_read_leaves_out_stderr tool_issue_view '{"number":1}' 'issue text' 'issue text'; }
_read_issue_view_values()  { assert_read_leaves_out_stderr tool_issue_view '{"number":1,"fields":"title","with_field_values":true,"jq_filter":".title"}' '{"title":"t"}' '"t"'; }
_read_issue_list()         { assert_read_leaves_out_stderr tool_issue_list '{}' '[]' '[]'; }
_read_issue_schema()       { assert_read_leaves_out_stderr tool_issue_schema '{"org":"shopware","jq_filter":".types[0].name"}' "${TYPES_JSON}" '"Bug"'; }
_read_job_view()           { assert_read_leaves_out_stderr tool_job_view '{"job_id":9}' 'job text' 'job text'; }
_read_job_logs()           { assert_read_leaves_out_stderr tool_job_logs '{"job_id":9}' 'log line' 'log line'; }
_read_job_annotations()    { assert_read_leaves_out_stderr tool_job_annotations '{"check_run_id":9}' '[]' '[]'; }
_read_label_list()         { assert_read_leaves_out_stderr tool_label_list '{}' '[]' '[]'; }
_read_project_list()       { assert_read_leaves_out_stderr tool_project_list '{"owner":"shopware","jq_filter":".projects[0].title"}' "${PROJECTS_JSON}" '"Board"'; }
_read_project_view()       { assert_read_leaves_out_stderr tool_project_view '{"owner":"shopware","number":1}' '[]' '[]'; }
_read_release_list()       { assert_read_leaves_out_stderr tool_release_list '{}' '[]' '[]'; }
_read_repo_tree()          { assert_read_leaves_out_stderr tool_repo_tree '{}' '[]' '[]'; }
_read_repo_tree_recursive() { assert_read_leaves_out_stderr tool_repo_tree '{"recursive":true}' '{"tree":[]}' '[]'; }
_read_repo_file()          { assert_read_leaves_out_stderr tool_repo_file '{"path":"a.txt"}' 'file text' 'file text'; }
_read_run_view()           { assert_read_leaves_out_stderr tool_run_view '{"run_id":5}' 'run text' 'run text'; }
_read_run_list()           { assert_read_leaves_out_stderr tool_run_list '{}' '[]' '[]'; }
_read_run_logs()           { assert_read_leaves_out_stderr tool_run_logs '{"run_id":5}' 'log line' 'log line'; }
_read_search()             { assert_read_leaves_out_stderr tool_search '{"search":"x"}' '[]' '[]'; }
_read_search_code()        { assert_read_leaves_out_stderr tool_search_code '{"search":"x"}' '[]' '[]'; }
_read_search_repos()       { assert_read_leaves_out_stderr tool_search_repos '{"search":"x"}' '[]' '[]'; }
_read_search_commits()     { assert_read_leaves_out_stderr tool_search_commits '{"search":"x"}' '[]' '[]'; }
_read_search_discussions() { assert_read_leaves_out_stderr tool_search_discussions '{"search":"x"}' '{"data":{"search":{"nodes":[]}}}' '[]'; }
_read_commit_pulls()       { assert_read_leaves_out_stderr tool_commit_pulls '{"sha":"abcdef1"}' '[]' '[]'; }
_read_api_read()           { assert_read_leaves_out_stderr tool_api_read '{"endpoint":"repos/shopware/shopware/pulls/1"}' '[]' '[]'; }

bats_test_function --description "pr_view: fields and jq_filter apply to stdout while gh prints a stderr notice" -- _read_pr_view
bats_test_function --description "pr_diff: success leaves gh's stderr out"                -- _read_pr_diff
bats_test_function --description "pr_list: success leaves gh's stderr out"                -- _read_pr_list
bats_test_function --description "pr_checks: success leaves gh's stderr out"              -- _read_pr_checks
bats_test_function --description "pr_comments: success leaves gh's stderr out"            -- _read_pr_comments
bats_test_function --description "pr_reviews: success leaves gh's stderr out"             -- _read_pr_reviews
bats_test_function --description "pr_files: success leaves gh's stderr out"               -- _read_pr_files
bats_test_function --description "pr_commits: success leaves gh's stderr out"             -- _read_pr_commits
bats_test_function --description "issue_view: success leaves gh's stderr out"             -- _read_issue_view
bats_test_function --description "issue_view with_field_values: success leaves gh's stderr out" -- _read_issue_view_values
bats_test_function --description "issue_list: success leaves gh's stderr out"             -- _read_issue_list
bats_test_function --description "issue_schema: success leaves gh's stderr out"           -- _read_issue_schema
bats_test_function --description "job_view: success leaves gh's stderr out"               -- _read_job_view
bats_test_function --description "job_logs: success leaves gh's stderr out"               -- _read_job_logs
bats_test_function --description "job_annotations: success leaves gh's stderr out"        -- _read_job_annotations
bats_test_function --description "label_list: success leaves gh's stderr out"             -- _read_label_list
bats_test_function --description "project_list: success leaves gh's stderr out"           -- _read_project_list
bats_test_function --description "project_view: success leaves gh's stderr out"           -- _read_project_view
bats_test_function --description "release_list: success leaves gh's stderr out"           -- _read_release_list
bats_test_function --description "repo_tree: success leaves gh's stderr out"              -- _read_repo_tree
bats_test_function --description "repo_tree recursive: success leaves gh's stderr out"    -- _read_repo_tree_recursive
bats_test_function --description "repo_file: success leaves gh's stderr out"              -- _read_repo_file
bats_test_function --description "run_view: success leaves gh's stderr out"               -- _read_run_view
bats_test_function --description "run_list: success leaves gh's stderr out"               -- _read_run_list
bats_test_function --description "run_logs: success leaves gh's stderr out"               -- _read_run_logs
bats_test_function --description "search: success leaves gh's stderr out"                 -- _read_search
bats_test_function --description "search_code: success leaves gh's stderr out"            -- _read_search_code
bats_test_function --description "search_repos: success leaves gh's stderr out"           -- _read_search_repos
bats_test_function --description "search_commits: success leaves gh's stderr out"         -- _read_search_commits
bats_test_function --description "search_discussions: success leaves gh's stderr out"     -- _read_search_discussions
bats_test_function --description "commit_pulls: success leaves gh's stderr out"           -- _read_commit_pulls
bats_test_function --description "api_read: success leaves gh's stderr out"               -- _read_api_read

@test "api_read: success with empty stdout leaves gh's stderr out" {
    GH_STUB_STDERR="${HINT}"

    run tool_api_read '{"endpoint":"repos/shopware/shopware/pulls/1/merge"}'

    assert_success
    assert_output ""
}

# =============================================================================
# Write tools: stdout when gh printed any, otherwise stderr
# =============================================================================

# Usage: assert_write_leaves_out_stderr <tool_fn> <args_json>
assert_write_leaves_out_stderr() {
    local fn="$1" args="$2"
    GH_STUB_OUTPUT="write result"
    GH_STUB_STDERR="${HINT}"
    run "${fn}" "${args}"
    assert_success
    assert_output "write result"
}

# Usage: assert_write_returns_stderr <tool_fn> <args_json>
assert_write_returns_stderr() {
    local fn="$1" args="$2"
    GH_STUB_STDERR="! Already done"
    run "${fn}" "${args}"
    assert_success
    assert_output "! Already done"
}

declare -A WRITE_ARGS=(
    [pr_create]='{"title":"t"}'
    [pr_edit]='{"number":1,"title":"t"}'
    [pr_ready]='{"number":1}'
    [pr_merge]='{"number":1}'
    [pr_close]='{"number":1}'
    [pr_reopen]='{"number":1}'
    [issue_create]='{"title":"t"}'
    [issue_edit]='{"number":1,"title":"t"}'
    [issue_close]='{"number":1}'
    [issue_reopen]='{"number":1}'
    [issue_comment]='{"number":1,"body":"b"}'
    [issue_type_set]='{"number":1,"type":"Bug"}'
    [issue_field_set]='{"number":1,"values":{"Points":3}}'
    [pr_review_submit]='{"number":1,"event":"approve"}'
    [pr_comment]='{"number":1,"body":"b"}'
    [pr_review_reply]='{"number":1,"comment_id":5,"body":"b"}'
    [label_add]='{"number":1,"type":"pr","labels":["bug"]}'
    [label_remove]='{"number":1,"type":"pr","labels":["bug"]}'
    [assignee_add]='{"number":1,"type":"issue","assignees":["someone"]}'
    [assignee_remove]='{"number":1,"type":"issue","assignees":["someone"]}'
    [sub_issue_add]='{"issue_number":1,"sub_issue_number":2}'
    [sub_issue_remove]='{"issue_number":1,"sub_issue_number":2}'
    [project_item_add]='{"number":1,"type":"issue","project":"Board"}'
    [project_status_set]='{"number":1,"type":"issue","project":"Board","status":"Done"}'
    [api]='{"endpoint":"repos/shopware/shopware/issues/1","method":"PATCH"}'
)

_write_batched_review() {
    "$1" tool_pr_review_submit "{\"number\":1,\"commit_id\":\"${COMMIT_ID}\",\"comments\":[{\"path\":\"a.txt\",\"line\":1,\"body\":\"n\"}]}"
}

for _tool in "${!WRITE_ARGS[@]}"; do
    eval "_write_stdout_${_tool}() { assert_write_leaves_out_stderr tool_${_tool} '${WRITE_ARGS[${_tool}]}'; }"
    eval "_write_stderr_${_tool}() { assert_write_returns_stderr tool_${_tool} '${WRITE_ARGS[${_tool}]}'; }"
    bats_test_function --description "${_tool}: success with stdout leaves gh's stderr out" -- "_write_stdout_${_tool}"
    bats_test_function --description "${_tool}: success with empty stdout returns gh's stderr" -- "_write_stderr_${_tool}"
done
unset _tool

_write_stdout_batched_review() { _write_batched_review assert_write_leaves_out_stderr; }
_write_stderr_batched_review() { _write_batched_review assert_write_returns_stderr; }
bats_test_function --description "pr_review_submit with comments: success with stdout leaves gh's stderr out" -- _write_stdout_batched_review
bats_test_function --description "pr_review_submit with comments: success with empty stdout returns gh's stderr" -- _write_stderr_batched_review

# =============================================================================
# Failure: stdout and stderr both reach the result
# =============================================================================

@test "api: a failed request returns gh's JSON body and its error line" {
    GH_STUB_OUTPUT='{"message":"Not Found","status":"404"}'
    GH_STUB_STDERR="gh: Not Found (HTTP 404)"
    GH_STUB_EXIT=1

    run tool_api_read '{"endpoint":"repos/shopware/shopware/pulls/999"}'

    assert_failure 1
    assert_output $'{"message":"Not Found","status":"404"}\ngh: Not Found (HTTP 404)'
}

@test "pr_checks: pending checks exit 8 and still return the table gh printed on stdout" {
    GH_STUB_OUTPUT=$'build\tpending\t0\thttps://example.com/run/1'
    GH_STUB_EXIT=8

    run tool_pr_checks '{"number":1}'

    assert_failure 8
    assert_output $'build\tpending\t0\thttps://example.com/run/1'
}

# =============================================================================
# Writes that feed gh a body on stdin
# =============================================================================

@test "pr_review_submit with comments sends the review body without a trailing newline" {
    GH_STUB_OUTPUT='{"id":99}'

    run tool_pr_review_submit "{\"number\":1,\"commit_id\":\"${COMMIT_ID}\",\"comments\":[{\"path\":\"a.txt\",\"line\":1,\"body\":\"n\"}]}"

    assert_success
    assert_equal "$(jq -c '.comments[0]' "${GH_STDIN_FILE}")" '{"path":"a.txt","line":1,"body":"n"}'
    assert_equal "$(tail -c 1 "${GH_STDIN_FILE}")" "}"
}

@test "issue_field_set sends the field values body without a trailing newline" {
    GH_STUB_OUTPUT='{"number":1}'

    run tool_issue_field_set '{"number":1,"values":{"Points":3}}'

    assert_success
    assert_equal "$(jq -c '.issue_field_values' "${GH_STDIN_FILE}")" '[{"field_id":8851,"value":3}]'
    assert_equal "$(tail -c 1 "${GH_STDIN_FILE}")" "}"
}
