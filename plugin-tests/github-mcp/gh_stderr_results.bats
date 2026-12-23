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

    # The stub prints GH_STUB_STDERR alongside successful results to model gh notices.
    gh() {
        case "$*" in
            "api --help") return 0 ;;
            "api repos/shopware/shopware/issues/"*' --jq has("pull_request")')
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "false"
                return 0 ;;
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
            "project view"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"number":1,"title":"Board","fields":{"totalCount":1}}'
                return 0 ;;
            "project field-list"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"fields":[{"id":"PVTF_title","name":"Title","type":"ProjectV2Field"}],"totalCount":1}'
                return 0 ;;
            "api repos/shopware/shopware/pulls/1 --jq .head.sha")
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' "${COMMIT_ID}"
                return 0 ;;
            *"/pulls/1/files?per_page=100&page=1"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '[{"filename":"a.txt","patch":"@@ -0,0 +1 @@\n+x"}]'
                return 0 ;;
            *"reviews(states: [PENDING]"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"data":{"repository":{"pullRequest":{"id":"PR_1","headRefOid":"0123456789abcdef0123456789abcdef01234567","reviews":{"nodes":[{"id":"PRR_pending","fullDatabaseId":"6462632635","state":"PENDING","body":"draft","commit":{"oid":"0123456789abcdef0123456789abcdef01234567"},"url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","author":{"login":"me"}}]}}}}}'
                return 0 ;;
            *"reviewThreads(first: 100"*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}'
                return 0 ;;
            "api repos/shopware/shopware/pulls/1/reviews/6462632635")
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
                return 0 ;;
            *"deletePullRequestReview("*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"data":{"deletePullRequestReview":{"pullRequestReview":{"id":"PRR_pending","state":"PENDING"}}}}'
                return 0 ;;
            *"resolveReviewThread("*)
                printf '%s\n' "${GH_STUB_STDERR}" >&2
                printf '%s\n' '{"data":{"resolveReviewThread":{"thread":{"id":"PRRT_1","isResolved":true}}}}'
                return 0 ;;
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

assert_read_json_leaves_out_stderr() {
    local fn="$1" args="$2" filter="$3"
    GH_STUB_STDERR="${HINT}"
    run "${fn}" "${args}"
    assert_success
    run jq -e "${filter}" <<< "${output}"
    assert_success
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
_read_project_view() {
    GH_STUB_STDERR="${HINT}"
    run tool_project_view '{"owner":"shopware","number":1}'
    assert_success
    run jq -es '. == [{"number":1,"title":"Board","fields":[{"id":"PVTF_title","name":"Title","type":"ProjectV2Field"}]}]' <<< "${output}"
    assert_success
}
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
# Fails when pr_threads includes gh's stderr notice in its successful output.
_read_pr_threads()        { assert_read_leaves_out_stderr tool_pr_threads '{"number":1}' '' '[]'; }
# Fails when pr_review_view includes gh's stderr notice in its successful output.
_read_pr_review_view()    { assert_read_json_leaves_out_stderr tool_pr_review_view '{"number":1}' '.review_id == "6462632635" and .state == "PENDING" and .comments == []'; }
# Fails when pr_review_validate includes gh's stderr notice in its successful output.
_read_pr_review_validate() { assert_read_json_leaves_out_stderr tool_pr_review_validate '{"number":1,"comments":[{"path":"a.txt","line":1}]}' '.results[0].status == "valid"'; }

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
bats_test_function --description "pr_threads: success leaves gh's stderr out"               -- _read_pr_threads
bats_test_function --description "pr_review_view: success leaves gh's stderr out"           -- _read_pr_review_view
bats_test_function --description "pr_review_validate: success leaves gh's stderr out"        -- _read_pr_review_validate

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

# Tools whose gh command can succeed with nothing on stdout.
EMPTY_STDOUT_TOOLS=(pr_close pr_reopen pr_ready pr_merge issue_close issue_reopen pr_review_submit project_status_set)

_write_batched_review() {
    "$1" tool_pr_review_submit "{\"number\":1,\"commit_id\":\"${COMMIT_ID}\",\"comments\":[{\"path\":\"a.txt\",\"line\":1,\"body\":\"n\"}]}"
}

for _tool in "${!WRITE_ARGS[@]}"; do
    eval "_write_stdout_${_tool}() { assert_write_leaves_out_stderr tool_${_tool} '${WRITE_ARGS[${_tool}]}'; }"
    bats_test_function --description "${_tool}: success with stdout leaves gh's stderr out" -- "_write_stdout_${_tool}"
done
for _tool in "${EMPTY_STDOUT_TOOLS[@]}"; do
    eval "_write_stderr_${_tool}() { assert_write_returns_stderr tool_${_tool} '${WRITE_ARGS[${_tool}]}'; }"
    bats_test_function --description "${_tool}: success with empty stdout returns gh's stderr" -- "_write_stderr_${_tool}"
done
unset _tool

_write_stdout_batched_review() { _write_batched_review assert_write_leaves_out_stderr; }
_write_stderr_batched_review() { _write_batched_review assert_write_returns_stderr; }
bats_test_function --description "pr_review_submit with comments: success with stdout leaves gh's stderr out" -- _write_stdout_batched_review
bats_test_function --description "pr_review_submit with comments: success with empty stdout returns gh's stderr" -- _write_stderr_batched_review

assert_write_json_leaves_out_stderr() {
    local fn="$1" args="$2" filter="$3"
    GH_STUB_STDERR="${HINT}"
    run "${fn}" "${args}"
    assert_success
    run jq -e "${filter}" <<< "${output}"
    assert_success
}

# Fails when pr_review_draft includes gh's stderr notice in its successful output.
_write_stdout_pr_review_draft() {
    assert_write_json_leaves_out_stderr tool_pr_review_draft '{"number":1,"body":"draft"}' '.review_id == "6462632635" and .body == "draft"'
}

# Fails when pr_review_delete includes gh's stderr notice in its successful output.
_write_stdout_pr_review_delete() {
    assert_write_json_leaves_out_stderr tool_pr_review_delete '{"number":1,"review_id":"6462632635"}' '.data.deletePullRequestReview.pullRequestReview.id == "PRR_pending"'
}

# Fails when pr_thread_set_resolved includes gh's stderr notice in its successful output.
_write_stdout_pr_thread_set_resolved() {
    assert_write_json_leaves_out_stderr tool_pr_thread_set_resolved '{"thread_id":"PRRT_1","resolved":true}' '.data.resolveReviewThread.thread.isResolved == true'
}

bats_test_function --description "pr_review_draft: success with stdout leaves gh's stderr out" -- _write_stdout_pr_review_draft
bats_test_function --description "pr_review_delete: success with stdout leaves gh's stderr out" -- _write_stdout_pr_review_delete
bats_test_function --description "pr_thread_set_resolved: success with stdout leaves gh's stderr out" -- _write_stdout_pr_thread_set_resolved

@test "api: a GET request with empty stdout leaves gh's stderr out" {
    GH_STUB_STDERR="${HINT}"

    run tool_api '{"endpoint":"repos/shopware/shopware/pulls/1/merge"}'

    assert_success
    assert_output ""
}

# =============================================================================
# Failure: stdout and stderr both reach the result
# =============================================================================

@test "api_read: a failed request returns gh's JSON body and its error line" {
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
