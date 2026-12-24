#!/usr/bin/env bats
# bats file_tags=github-mcp,api-blocking
# Tests for check-api-tools.sh MCP API tool blocking hook
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

CONFIG_PREFIX="gh-tooling"

# Helper: create hook input for an MCP api tool call
make_api_input() {
    local tool_name="$1" endpoint="$2" method="${3:-GET}"
    jq -cn \
        --arg tool_name "${tool_name}" \
        --arg endpoint "${endpoint}" \
        --arg method "${method}" \
        --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: $endpoint, method: $method}}'
}

run_api_hook() {
    local tool_name="$1" endpoint="$2" method="${3:-GET}"
    local input
    input=$(make_api_input "${tool_name}" "${endpoint}" "${method}")
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
}

run_api_hook_with_body() {
    local tool_name="$1" endpoint="$2" method="$3" body="$4"
    local input
    input=$(jq -cn --arg tool_name "${tool_name}" --arg endpoint "${endpoint}" --arg method "${method}" --argjson body "${body}" \
        --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: $endpoint, method: $method, body: $body}}')
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
}

assert_graphql_mutation_blocked() {
    local query="$1" variables="$2"
    shift 2
    local body expected
    body=$(jq -cn --arg query "${query}" --argjson variables "${variables}" '{query: $query, variables: $variables}')
    run_api_hook_with_body "${WRITE_TOOL}" "graphql" "POST" "${body}"
    assert_failure 2
    for expected in "$@"; do
        assert_output --partial "${expected}"
    done
}

READ_TOOL="mcp__plugin_github-mcp_gh-tooling__api_read"
WRITE_TOOL="mcp__plugin_github-mcp_gh-tooling-write__api"
CODEX_READ_TOOL="mcp__gh_tooling__api_read"
CODEX_WRITE_TOOL="mcp__gh_tooling_write__api"

# ============================================================================
# Read API tool blocking (block_api_tool_read: true)
# ============================================================================

setup_read_blocking() {
    setup_config "gh-tooling" '{"block_api_tool_read": true}'
}

@test "read api: blocks pulls/N/comments → suggests pr_comments" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_failure 2
    assert_output --partial "pr_comments"
}

@test "read api: blocks pulls/N/reviews → suggests pr_reviews" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/reviews"
    assert_failure 2
    assert_output --partial "pr_reviews"
}

# The listed PR read routes and a query string on the list endpoint keep
# their dedicated tool.
_test_pr_route_blocked() {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "$1"
    assert_failure 2
    assert_output --partial "$2"
}
bats_test_function --description "read api: blocks pulls/N/comments with a query string → suggests pr_comments" -- _test_pr_route_blocked "repos/shopware/shopware/pulls/123/comments?per_page=100" "pr_comments"
bats_test_function --description "read api: blocks pulls/N/files with a trailing slash → suggests pr_files" -- _test_pr_route_blocked "repos/shopware/shopware/pulls/123/files/" "pr_files"

@test "read api: blocks pulls/N/reviews/ID/comments → suggests pr_review_view" {
    # Fails when the review-scoped comments route falls through unblocked or routes to pr_reviews.
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/reviews/456/comments"
    assert_failure 2
    assert_output --partial "pr_review_view"
    refute_output --partial "pr_reviews"
}

@test "read api: blocks pulls/N/reviews/ID → suggests pr_review_view" {
    # Fails when a single review route falls through unblocked or routes to pr_reviews.
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/reviews/456"
    assert_failure 2
    assert_output --partial "pr_review_view"
    refute_output --partial "pr_reviews"
}

@test "read api: blocks actions/jobs/N/logs → suggests job_logs" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/actions/jobs/456/logs"
    assert_failure 2
    assert_output --partial "job_logs"
}

@test "read api: blocks contents/ → suggests repo_tree or repo_file" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/contents/src"
    assert_failure 2
    assert_output --partial "repo_tree"
}

@test "read api: blocks GET issues/N/issue-field-values → suggests issue_view" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/issues/123/issue-field-values"
    assert_failure 2
    assert_output --partial "issue_view"
}

@test "read api: blocks GET issues/N → suggests issue_view" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/issues/123"
    assert_failure 2
    assert_output --partial "issue_view"
}

@test "read api: blocks GET issues/N/comments → suggests pr_review_snapshot or issue_view" {
    # Fails when the conversation comments route falls through, or suggests
    # with_comments, which leaves hidden comments out.
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/issues/123/comments?per_page=100"
    assert_failure 2
    assert_output --partial 'pr_review_snapshot with number and sections ["issue_comments"]'
    assert_output --partial 'issue_view with number and fields "comments"'
    refute_output --partial "with_comments"
}

# Spellings that fetch the same issue: a leading slash, a query string, a
# fragment gh drops before sending, a trailing slash, and gh's placeholders.
_test_issue_spelling_blocked() {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "$1"
    assert_failure 2
    assert_output --partial "issue_view"
}
bats_test_function --description "read api: blocks /repos/O/R/issues/N"          -- _test_issue_spelling_blocked "/repos/shopware/shopware/issues/123"
bats_test_function --description "read api: blocks issues/N with a query string" -- _test_issue_spelling_blocked "repos/shopware/shopware/issues/123?per_page=1"
bats_test_function --description "read api: blocks issues/N with a fragment"     -- _test_issue_spelling_blocked "repos/shopware/shopware/issues/123#top"
bats_test_function --description "read api: blocks issues/N/ with a trailing slash" -- _test_issue_spelling_blocked "repos/shopware/shopware/issues/123/"
bats_test_function --description "read api: blocks issues/N with gh's placeholders" -- _test_issue_spelling_blocked "repos/{owner}/{repo}/issues/123"

@test "read api: allows issues/N/timeline, which has no dedicated tool" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/issues/123/timeline"
    assert_success
}

@test "read api: allows search/issues whose query names an issue path" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "search/issues?q=https://api.github.com/repos/shopware/shopware/issues/1"
    assert_success
}

@test "read api: allows search/code, which search_code cannot fully replace" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "search/code?q=addClass+removeClass+repo:shopware/shopware"
    assert_success
}

@test "read api: blocks orgs/N/issue-types → suggests issue_schema" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "orgs/shopware/issue-types"
    assert_failure 2
    assert_output --partial "issue_schema"
}

@test "read api: blocks orgs/N/issue-fields → suggests issue_schema" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "orgs/shopware/issue-fields"
    assert_failure 2
    assert_output --partial "issue_schema"
}

@test "read api: allows unknown endpoint" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/actions/runs/123/jobs"
    assert_success
}

# A route named only in the query string of a path with no dedicated tool. The
# call is allowed when the rules match the path alone and blocked when they match
# the raw endpoint.
_test_read_query_text_allowed() {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "$1"
    assert_success
}
bats_test_function --description "read api: allows a pulls/N/comments route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/pulls/123/comments"
bats_test_function --description "read api: allows a pulls/N/reviews route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/pulls/123/reviews"
bats_test_function --description "read api: allows a pulls/N/files route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/pulls/123/files"
bats_test_function --description "read api: allows a pulls/N/commits route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/pulls/123/commits"
bats_test_function --description "read api: allows an actions/jobs/N/logs route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/actions/jobs/456/logs"
bats_test_function --description "read api: allows an actions/jobs/N route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/actions/jobs/456"
bats_test_function --description "read api: allows a check-runs/N/annotations route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/check-runs/789/annotations"
bats_test_function --description "read api: allows a commits/SHA/pulls route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/commits/15a7c2bb86/pulls"
bats_test_function --description "read api: allows a git/trees/ route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/git/trees/main"
bats_test_function --description "read api: allows a contents/ route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/contents/src"
bats_test_function --description "read api: allows a labels route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/labels"
bats_test_function --description "read api: allows an issues/N/issue-field-values route that is only query text" -- _test_read_query_text_allowed "search/issues?q=repos/shopware/shopware/issues/123/issue-field-values"
bats_test_function --description "read api: allows an orgs/N/issue-types route that is only query text" -- _test_read_query_text_allowed "search/issues?q=orgs/shopware/issue-types"
bats_test_function --description "read api: allows an orgs/N/issue-fields route that is only query text" -- _test_read_query_text_allowed "search/issues?q=orgs/shopware/issue-fields"

@test "read api: allows search/labels, which has no dedicated tool" {
    # Fails if the labels rule matches any path ending in labels.
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "search/labels?q=bug"
    assert_success
}

@test "read api: blocks repos/O/R/labels → suggests label_list" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/labels"
    assert_failure 2
    assert_output --partial "label_list"
}

@test "read api: allows when block_api_tool_read is false" {
    setup_config "gh-tooling" '{"block_api_tool_read": false}'
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_success
}

@test "read api: allows when block_api_tool_read absent" {
    setup_config "gh-tooling" '{}'
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_success
}

@test "read api: block_api_tool_write alone leaves the read tool allowed" {
    setup_config "gh-tooling" '{"block_api_tool_write": true}'
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_success
}

@test "read api: enforce_mcp_tools false overrides API blocking" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": false, "block_api_tool_read": true}'
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_success
}

@test "Codex read api: loads .codex config from cwd and blocks dedicated endpoint" {
    setup_codex_config "gh-tooling" '{"block_api_tool_read": true}'
    run_api_hook "${CODEX_READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_failure 2
    assert_output --partial "pr_comments"
}

# ============================================================================
# Write API tool blocking (block_api_tool_write: true)
# ============================================================================

setup_write_blocking() {
    setup_config "gh-tooling" '{"block_api_tool_write": true}'
}

@test "write api: blocks GET issues/N → suggests issue_view" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123"
    assert_failure 2
    assert_output --partial "issue_view"
}

@test "write api: blocks POST pulls → suggests pr_create" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls" "POST"
    assert_failure 2
    assert_output --partial "pr_create"
}

@test "write api: blocks PUT pulls/N/merge → suggests pr_merge" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/merge" "PUT"
    assert_failure 2
    assert_output --partial "pr_merge"
}

@test "write api: blocks POST issues → suggests issue_create" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues" "POST"
    assert_failure 2
    assert_output --partial "issue_create"
}

@test "write api: blocks issues with a body and no method → suggests issue_create" {
    # Fails if the hook resolves an omitted method to GET for a call that carries a body, which lets a write past the block.
    setup_write_blocking
    local input
    input=$(jq -cn --arg tool_name "${WRITE_TOOL}" --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: "repos/shopware/shopware/issues", body: {title: "Release notes"}}}')
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
    assert_failure 2
    assert_output --partial "issue_create"
}

@test "write api: blocks issues with a serialized string body and no method → suggests issue_create" {
    # Fails if the hook treats a JSON string body as absent and resolves the call to GET.
    setup_write_blocking
    local body='{"title": "Release notes"}'
    local input
    input=$(jq -cn --arg tool_name "${WRITE_TOOL}" --arg body "${body}" --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: "repos/shopware/shopware/issues", body: $body}}')
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
    assert_failure 2
    assert_output --partial "issue_create"
}

@test "write api: blocks PATCH issues/comments/ID with a body → suggests comment_edit" {
    # Fails if a body replaces an explicit PATCH method and the call slips past the comment_edit rule.
    setup_write_blocking
    local input
    input=$(jq -cn --arg tool_name "${WRITE_TOOL}" --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: "repos/shopware/shopware/issues/comments/123", method: "PATCH", body: {body: "Updated comment"}}}')
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
    assert_failure 2
    assert_output --partial "comment_edit"
}

@test "write api: blocks POST issues/N/labels with a body → suggests label_add" {
    # Fails if the body-enabled labels write has no label_add rule.
    setup_write_blocking
    run_api_hook_with_body "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/labels" "POST" '{"labels":["bug"]}'
    assert_failure 2
    assert_output --partial "label_add"
}

@test "write api: blocks DELETE issues/N/labels/NAME → suggests label_remove" {
    # Fails if DELETE on the labels path falls into the label_add branch.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/labels/bug" "DELETE"
    assert_failure 2
    assert_output --partial "label_remove"
}

@test "write api: blocks POST issues/N/assignees with a body → suggests assignee_add" {
    # Fails if the body-enabled assignees write has no assignee_add rule.
    setup_write_blocking
    run_api_hook_with_body "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/assignees" "POST" '{"assignees":["octocat"]}'
    assert_failure 2
    assert_output --partial "assignee_add"
}

@test "write api: blocks DELETE issues/N/assignees → suggests assignee_remove" {
    # Fails if DELETE on the assignees path falls into the assignee_add branch.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/assignees" "DELETE"
    assert_failure 2
    assert_output --partial "assignee_remove"
}

@test "write api: blocks POST issues/N/sub_issues with a body → suggests sub_issue_add" {
    # Fails if the body-enabled sub-issue write has no sub_issue_add rule.
    setup_write_blocking
    run_api_hook_with_body "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/sub_issues" "POST" '{"sub_issue_id":456}'
    assert_failure 2
    assert_output --partial "sub_issue_add"
}

@test "write api: blocks DELETE issues/N/sub_issue → suggests sub_issue_remove" {
    # Fails if DELETE on the sub-issue path falls into the sub_issue_add branch.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/sub_issue" "DELETE"
    assert_failure 2
    assert_output --partial "sub_issue_remove"
}

@test "write api: blocks PATCH pulls/N with a body → suggests pr_edit" {
    # Fails if the body-enabled PR metadata write has no pr_edit rule.
    setup_write_blocking
    run_api_hook_with_body "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123" "PATCH" '{"title":"Fix"}'
    assert_failure 2
    assert_output --partial "pr_edit"
}

@test "write api: blocks a GraphQL closeIssue mutation with a body and no method → suggests issue_close" {
    # Fails if the write gate does not inspect body.query and resolve the omitted method to POST.
    setup_write_blocking
    local query body
    query="mutation(\$id: ID!) { closeIssue(input: {issueId: \$id}) { issue { number } } }"
    body=$(jq -cn --arg query "${query}" '{query: $query, variables: {id: "I_1"}}')
    run_api_hook_with_body "${WRITE_TOOL}" "graphql" "" "${body}"
    assert_failure 2
    assert_output --partial "issue_close"
}

@test "write api: blocks a multiline aliased GraphQL label mutation → suggests label_add" {
    # Fails if only single-line root fields are matched or aliases hide the mutation name.
    setup_write_blocking
    local query body
    query=$'mutation Label($id: ID!) {\n  add: addLabelsToLabelable(input: {labelableId: $id}) { clientMutationId }\n}'
    body=$(jq -cn --arg query "${query}" '{query: $query}')
    run_api_hook_with_body "${WRITE_TOOL}" "graphql" "POST" "${body}"
    assert_failure 2
    assert_output --partial "label_add"
}

@test "write api: blocks a GraphQL PR close mutation in a string body → suggests pr_close" {
    # Fails if the GraphQL query is read only from object bodies.
    setup_write_blocking
    local body='{"query": "mutation { closePullRequest(input: {pullRequestId: \"PR_1\"}) { pullRequest { id } } }"}'
    local input
    input=$(jq -cn --arg tool_name "${WRITE_TOOL}" --arg body "${body}" --arg cwd "${HOOK_CWD:-${CLAUDE_PROJECT_DIR:-}}" \
        '{cwd: $cwd, tool_name: $tool_name, tool_input: {endpoint: "graphql", method: "POST", body: $body}}')
    run bash -c 'printf "%s" "$1" | bash "$2"' _ "${input}" "${SCRIPTS_DIR}/check-api-tools.sh"
    assert_failure 2
    assert_output --partial "pr_close"
}

@test "write api: allows a GraphQL query at endpoint graphql" {
    # Fails if the rule blocks every POST to endpoint graphql.
    setup_write_blocking
    run_api_hook_with_body "${WRITE_TOOL}" "graphql" "POST" '{"query":"query { viewer { login } }"}'
    assert_success
}

@test "write api: allows a GraphQL mutation without a dedicated write tool" {
    # Fails if the rule blocks every mutation instead of only covered ones.
    setup_write_blocking
    local query body
    query="mutation(\$id: ID!) { pinIssue(input: {issueId: \$id}) { issue { id } } }"
    body=$(jq -cn --arg query "${query}" '{query: $query, variables: {id: "I_1"}}')
    run_api_hook_with_body "${WRITE_TOOL}" "graphql" "POST" "${body}"
    assert_success
}

@test "write api: blocks a GraphQL resolveReviewThread mutation → suggests pr_thread_set_resolved" {
    # Fails when the resolveReviewThread mutation has no dedicated-tool rule.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$threadId: ID!) { resolveReviewThread(input: {threadId: \$threadId}) { thread { id isResolved } } }" \
        '{"threadId":"PRRT_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_thread_set_resolved MCP tool instead."
}

@test "write api: blocks a GraphQL unresolveReviewThread mutation → suggests pr_thread_set_resolved" {
    # Fails when the unresolveReviewThread branch of the rule is missing.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$threadId: ID!) { unresolveReviewThread(input: {threadId: \$threadId}) { thread { id isResolved } } }" \
        '{"threadId":"PRRT_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_thread_set_resolved MCP tool instead."
}

@test "write api: blocks a GraphQL addPullRequestReview mutation with or without an event → suggests pr_review_draft and pr_review_submit" {
    # Fails when creating a draft through GraphQL is no longer routed to the draft tool or the event form loses the submit distinction.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$pr: ID!, \$body: String!) { addPullRequestReview(input: {pullRequestId: \$pr, body: \$body}) { pullRequestReview { id } } }" \
        '{"pr":"PR_1","body":"draft"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_draft MCP tool instead." \
        "Use pr_review_draft without an event to create or update a pending review draft, or pr_review_submit with an event to submit a review."
    assert_graphql_mutation_blocked \
        "mutation(\$pr: ID!, \$event: PullRequestReviewEvent!) { addPullRequestReview(input: {pullRequestId: \$pr, event: \$event}) { pullRequestReview { id } } }" \
        '{"pr":"PR_1","event":"APPROVE"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_draft MCP tool instead." \
        "Use pr_review_draft without an event to create or update a pending review draft, or pr_review_submit with an event to submit a review."
}

@test "write api: blocks a GraphQL addPullRequestReviewThread mutation → suggests pr_review_draft" {
    # Fails when adding a draft thread through GraphQL has no dedicated-tool rule.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$review: ID!) { addPullRequestReviewThread(input: {pullRequestReviewId: \$review, path: \"a\", line: 1, body: \"b\"}) { thread { id } } }" \
        '{"review":"PRR_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_draft MCP tool instead."
}

@test "write api: blocks a GraphQL submitPullRequestReview mutation → suggests pr_review_submit" {
    # Fails when the GraphQL submit mutation loses its dedicated-tool rule.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$review: ID!) { submitPullRequestReview(input: {pullRequestReviewId: \$review, event: COMMENT}) { pullRequestReview { id } } }" \
        '{"review":"PRR_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_submit MCP tool instead."
}

@test "write api: blocks a GraphQL deletePullRequestReview mutation → suggests pr_review_delete" {
    # Fails when deleting a pending review through GraphQL has no dedicated-tool rule.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$review: ID!) { deletePullRequestReview(input: {pullRequestReviewId: \$review}) { pullRequestReview { id } } }" \
        '{"review":"PRR_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_delete MCP tool instead."
}

@test "write api: blocks a GraphQL deletePullRequestReviewComment mutation → suggests pr_review_draft" {
    # Fails when deleting a draft comment through GraphQL has no dedicated-tool rule.
    setup_write_blocking
    assert_graphql_mutation_blocked \
        "mutation(\$id: ID!) { deletePullRequestReviewComment(input: {id: \$id}) { pullRequestReviewComment { id } } }" \
        '{"id":"PRRC_1"}' \
        "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_draft MCP tool instead."
}

@test "write api: blocks POST issues/N/comments → suggests issue_comment" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/comments" "POST"
    assert_failure 2
    assert_output --partial "issue_comment"
}

@test "write api: blocks PUT issues/N/issue-field-values → suggests issue_field_set" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/issue-field-values" "PUT"
    assert_failure 2
    assert_output --partial "issue_field_set"
}

@test "write api: blocks DELETE issues/N/issue-field-values/M → suggests issue_field_set" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/issue-field-values/8847" "DELETE"
    assert_failure 2
    assert_output --partial "issue_field_set"
}

@test "write api: blocks PATCH issues/N → suggests issue_edit or issue_type_set" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123" "PATCH"
    assert_failure 2
    assert_output --partial "issue_type_set"
}

@test "write api: blocks PATCH issues/N with a query string" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123?foo=bar" "PATCH"
    assert_failure 2
    assert_output --partial "issue_type_set"
}

@test "write api: a GET of issue-field-values goes to issue_view, not issue_field_set" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123/issue-field-values" "GET"
    assert_failure 2
    assert_output --partial "issue_view"
    refute_output --partial "issue_field_set"
}

@test "write api: blocks POST pulls/N/reviews → suggests pr_review_draft and pr_review_submit" {
    # Fails when the reviews POST rule stops naming the draft tool.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/reviews" "POST"
    assert_failure 2
    assert_output --partial "pr_review_draft"
    assert_output --partial "pr_review_submit"
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_draft or mcp__plugin_github-mcp_gh-tooling-write__pr_review_submit MCP tool instead."
}

@test "write api: blocks POST pulls/N/reviews/ID/events → suggests pr_review_submit" {
    # Fails when the pending submit events route has no dedicated-tool rule.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/reviews/456/events" "POST"
    assert_failure 2
    assert_output --partial "pr_review_submit"
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_submit MCP tool instead."
    refute_output --partial "pr_review_draft"
}

@test "write api: blocks DELETE pulls/N/reviews/ID → suggests pr_review_delete" {
    # Fails when the pending delete route has no dedicated-tool rule.
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/reviews/456" "DELETE"
    assert_failure 2
    assert_output --partial "pr_review_delete"
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling-write__pr_review_delete MCP tool instead."
    refute_output --partial "comment_edit"
}

@test "write api: blocks POST pulls/N/comments/M/replies → suggests pr_review_reply" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/comments/456/replies" "POST"
    assert_failure 2
    assert_output --partial "pr_review_reply"
}

@test "write api: blocks PATCH issues/comments/ID → suggests comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/comments/456" "PATCH"
    assert_failure 2
    assert_output --partial "comment_edit"
    refute_output --partial "issue_edit"
}

@test "write api: the PATCH issues/comments/ID block takes the url from issue_view or pr_view comments, not pr_comments" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/comments/456" "PATCH"
    assert_failure 2
    assert_output --partial "issue_view or pr_view with fields=comments"
    refute_output --partial "pr_comments"
}

@test "write api: blocks PATCH pulls/comments/ID → suggests comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/comments/456" "PATCH"
    assert_failure 2
    assert_output --partial "comment_edit"
    assert_output --partial "pr_comments"
}

@test "write api: blocks PUT pulls/N/reviews/ID → suggests comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/reviews/456" "PUT"
    assert_failure 2
    assert_output --partial "comment_edit"
    refute_output --partial "pr_review_submit"
}

@test "write api: a comment path only in the query string of another PATCH endpoint is not redirected to comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/labels/bug?next=repos/shopware/shopware/issues/comments/456" "PATCH"
    assert_success
}

@test "write api: a review path only in the query string of another PUT endpoint is not redirected to comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/requested_reviewers?next=repos/shopware/shopware/pulls/123/reviews/456" "PUT"
    assert_success
}

@test "write api: POST pulls/N/reviews still suggests pr_review_submit, not comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/reviews" "POST"
    assert_failure 2
    assert_output --partial "pr_review_submit"
    refute_output --partial "comment_edit"
}

@test "write api: DELETE issues/comments/ID is not redirected to comment_edit" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/comments/456" "DELETE"
    assert_success
}

@test "Codex write api: PATCH issues/comments/ID suggests comment_edit" {
    setup_codex_config "gh-tooling" '{"block_api_tool_write": true}'
    run_api_hook "${CODEX_WRITE_TOOL}" "repos/shopware/shopware/issues/comments/456" "PATCH"
    assert_failure 2
    assert_output --partial "comment_edit"
}

@test "write api: allows unknown write endpoint" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/releases" "POST"
    assert_success
}

@test "write api: allows when block_api_tool_write is false" {
    setup_config "gh-tooling" '{"block_api_tool_write": false}'
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls" "POST"
    assert_success
}

@test "write api: block_api_tool_read alone leaves the write tool allowed" {
    setup_config "gh-tooling" '{"block_api_tool_read": true}'
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/comments" "GET"
    assert_success
}

@test "write api: also blocks read endpoints" {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/pulls/123/comments" "GET"
    assert_failure 2
    assert_output --partial "pr_comments"
}

@test "Codex write api: recognizes the sanitized write-server namespace" {
    setup_codex_config "gh-tooling" '{"block_api_tool_write": true}'
    run_api_hook "${CODEX_WRITE_TOOL}" "repos/shopware/shopware/pulls" "POST"
    assert_failure 2
    assert_output --partial "pr_create"
}

# A route named only in the query string of a write path with no dedicated
# tool. The call is allowed when the rules match the path alone and blocked
# when they match the raw endpoint.
_test_write_query_text_allowed() {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "$1" "$2"
    assert_success
}
bats_test_function --description "write api: allows a pulls route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/pulls/123/comments?q=repos/shopware/shopware/pulls" "POST"
bats_test_function --description "write api: allows an issues route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/pulls/123/comments?q=repos/shopware/shopware/issues" "POST"
bats_test_function --description "write api: allows an issues/N/comments route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/pulls/123/comments?q=repos/shopware/shopware/issues/123/comments" "POST"
bats_test_function --description "write api: allows a pulls/N/comments/M/replies route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/pulls/123/comments?q=repos/shopware/shopware/pulls/123/comments/456/replies" "POST"
bats_test_function --description "write api: allows a pulls/N/reviews route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/pulls/123/comments?q=repos/shopware/shopware/pulls/123/reviews" "POST"
bats_test_function --description "write api: allows a pulls/N/merge route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/issues/123/lock?q=repos/shopware/shopware/pulls/123/merge" "PUT"
bats_test_function --description "write api: allows an issues/N/issue-field-values route that is only query text" -- _test_write_query_text_allowed "repos/shopware/shopware/issues/123/lock?q=repos/shopware/shopware/issues/123/issue-field-values" "PUT"

_test_write_route_blocked() {
    setup_write_blocking
    run_api_hook "${WRITE_TOOL}" "$1" "$2"
    assert_failure 2
    assert_output --partial "$3"
}
bats_test_function --description "write api: blocks POST pulls with a query string → suggests pr_create" -- _test_write_route_blocked "repos/shopware/shopware/pulls?per_page=1" "POST" "pr_create"
bats_test_function --description "write api: blocks PUT pulls/N/merge with a query string → suggests pr_merge" -- _test_write_route_blocked "repos/shopware/shopware/pulls/123/merge?per_page=1" "PUT" "pr_merge"
bats_test_function --description "write api: blocks POST issues with a query string → suggests issue_create" -- _test_write_route_blocked "repos/shopware/shopware/issues?per_page=1" "POST" "issue_create"
bats_test_function --description "write api: blocks POST issues/N/comments with a query string → suggests issue_comment" -- _test_write_route_blocked "repos/shopware/shopware/issues/123/comments?per_page=1" "POST" "issue_comment"
bats_test_function --description "write api: blocks PUT issues/N/issue-field-values with a query string → suggests issue_field_set" -- _test_write_route_blocked "repos/shopware/shopware/issues/123/issue-field-values?per_page=1" "PUT" "issue_field_set"
bats_test_function --description "write api: blocks POST pulls/N/comments/M/replies with a query string → suggests pr_review_reply" -- _test_write_route_blocked "repos/shopware/shopware/pulls/123/comments/456/replies?per_page=1" "POST" "pr_review_reply"
bats_test_function --description "write api: blocks POST pulls/N/reviews with a query string → suggests pr_review_submit" -- _test_write_route_blocked "repos/shopware/shopware/pulls/123/reviews?per_page=1" "POST" "pr_review_submit"

# ============================================================================
# pi: block messages name the tools as a codemode script calls them
# ============================================================================

PI_READ_TOOL="mcp__gh_tooling__api_read"
PI_WRITE_TOOL="mcp__gh_tooling_write__api"

# Point the hook at a pi project whose .pi config holds the given JSON.
# Args: $1=JSON config
setup_pi_config() {
    unset CLAUDE_PROJECT_DIR
    export GITHUB_MCP_HOST="pi"
    export HOOK_CWD="${BATS_TEST_TMPDIR}/pi-project"
    mkdir -p "${HOOK_CWD}/.pi"
    printf '%s\n' "$1" > "${HOOK_CWD}/.pi/.mcp-gh-tooling.json"
}

# bats test_tags=host,pi
@test "pi read api: the block message names pr_files as a codemode call and keeps jq_filter" {
    # Fails when the pi message keeps the Codex form, or when the parameter jq_filter is rewritten
    # as if it were a tool.
    setup_pi_config '{"block_api_tool_read": true}'
    run_api_hook "${PI_READ_TOOL}" "repos/shopware/shopware/pulls/123/files"
    assert_failure 2
    assert_output "Call tools.mcp__gh_tooling__pr_files(...) from a codemode script instead.

Bad command detected: api GET repos/shopware/shopware/pulls/123/files

Use tools.mcp__gh_tooling__pr_files(...) with number and optional jq_filter."
}

# bats test_tags=host,pi
@test "pi write api: the block message calls write tools on the write server and read tools on the read server" {
    # Fails when every name is put on one server: the model would call tools.mcp__gh_tooling__comment_edit
    # or tools.mcp__gh_tooling_write__issue_view, neither of which pi has.
    setup_pi_config '{"block_api_tool_write": true}'
    run_api_hook "${PI_WRITE_TOOL}" "repos/shopware/shopware/issues/comments/456" "PATCH"
    assert_failure 2
    assert_line --index 0 "Call tools.mcp__gh_tooling_write__comment_edit(...) from a codemode script instead."
    assert_line --index 2 "Use tools.mcp__gh_tooling_write__comment_edit(...) with the comment's url and the new body. Take the url from the comment's own url field in tools.mcp__gh_tooling__issue_view(...) or tools.mcp__gh_tooling__pr_view(...) with fields=comments, or from the one tools.mcp__gh_tooling_write__issue_comment(...) or tools.mcp__gh_tooling_write__pr_comment(...) returned."
}

# bats test_tags=host,pi
@test "pi read api: a bare compound tool argument names both tools as codemode calls" {
    # Fails when a bare tool argument is only rewritten when it carries a server prefix, or when
    # the second side of "repo_tree or repo_file" is left bare.
    setup_pi_config '{"block_api_tool_read": true}'
    run_api_hook "${PI_READ_TOOL}" "repos/shopware/shopware/contents/src"
    assert_failure 2
    assert_line --index 0 "Call tools.mcp__gh_tooling__repo_tree(...) or tools.mcp__gh_tooling__repo_file(...) from a codemode script instead."
    assert_line --index 2 "Use tools.mcp__gh_tooling__repo_tree(...) for directory listings or tools.mcp__gh_tooling__repo_file(...) for file content."
}

# bats test_tags=config
@test "read api: malformed config fails closed" {
    setup_config "gh-tooling" '{not json'
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_failure 2
    assert_output --partial "cannot read config"
}

# bats test_tags=config
@test "write api: a config that is valid JSON but not an object fails closed" {
    setup_config "gh-tooling" '[]'
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues" "POST"
    assert_failure 2
    assert_output --partial "config must be one JSON object"
}

@test "read api: Claude block message uses the server-qualified tool name" {
    setup_read_blocking
    run_api_hook "${READ_TOOL}" "repos/shopware/shopware/pulls/123/comments"
    assert_failure 2
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling__pr_comments MCP tool instead."
}

@test "write api: Claude block message qualifies both tools in an or-list" {
    setup_config "gh-tooling" '{"block_api_tool_write": true}'
    run_api_hook "${WRITE_TOOL}" "repos/shopware/shopware/issues/123" "PATCH"
    assert_failure 2
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling-write__issue_edit or mcp__plugin_github-mcp_gh-tooling-write__issue_type_set MCP tool instead."
}
