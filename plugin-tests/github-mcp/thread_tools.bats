#!/usr/bin/env bats
# bats file_tags=github-mcp,thread-tools
# Tests for pr_threads, pr_thread_set_resolved, and the pr_review_reply thread_id path
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/review_fixtures'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/graphql.sh"
    source "${GH_LIB_DIR}/review_json.sh"
    source "${GH_LIB_DIR}/threads.sh"
    source "${GH_LIB_DIR}/review_write.sh"
    source "${GH_LIB_DIR}/threads_write.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    : > "${GH_ARGS_FILE}"

    GH_STUB_THREADS_FIRST_OUTPUT=""
    GH_STUB_REPLY_PREFLIGHT_OUTPUT=""
    GH_STUB_REPLY_MUTATION_OUTPUT=""
    GH_STUB_RESOLVE_OUTPUT=""
    GH_STUB_UNRESOLVE_OUTPUT=""
    GH_STUB_GRAPHQL_EXIT=0
    GH_STUB_GRAPHQL_STDERR=""

    gh() {
        printf '%s\n' "$*" >> "${GH_ARGS_FILE}"
        [[ -z "${GH_STUB_GRAPHQL_STDERR}" ]] || printf '%s\n' "${GH_STUB_GRAPHQL_STDERR}" >&2

        if [[ "$*" == *"addPullRequestReviewThreadReply"* ]]; then
            [[ -n "${GH_STUB_REPLY_MUTATION_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_REPLY_MUTATION_OUTPUT}"
            return "${GH_STUB_REPLY_MUTATION_EXIT:-${GH_STUB_GRAPHQL_EXIT}}"
        fi

        if [[ "$*" == *"{ unresolveReviewThread("* ]]; then
            [[ -n "${GH_STUB_UNRESOLVE_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_UNRESOLVE_OUTPUT}"
            return "${GH_STUB_GRAPHQL_EXIT}"
        fi
        if [[ "$*" == *"{ resolveReviewThread("* ]]; then
            [[ -n "${GH_STUB_RESOLVE_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_RESOLVE_OUTPUT}"
            return "${GH_STUB_GRAPHQL_EXIT}"
        fi

        if [[ "$*" == *"reviews(states: [PENDING]"* ]]; then
            [[ -n "${GH_STUB_REPLY_PREFLIGHT_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_REPLY_PREFLIGHT_OUTPUT}"
            return "${GH_STUB_GRAPHQL_EXIT}"
        fi

        local arg cursor=""
        if [[ "$*" == *"reviewThreads(first: 100"* ]]; then
            for arg in "$@"; do
                [[ "${arg}" == threadsCursor=* ]] && cursor="${arg#threadsCursor=}"
            done
            local var="GH_STUB_THREADS_FIRST_OUTPUT"
            [[ -n "${cursor}" ]] && var="GH_STUB_THREADS_${cursor}_OUTPUT"
            [[ -n "${!var:-}" ]] && printf '%s\n' "${!var}"
            return "${GH_STUB_GRAPHQL_EXIT}"
        fi

        # shellcheck disable=SC2016  # literal GraphQL text, not a shell variable
        if [[ "$*" == *'node(id: $threadId)'* ]]; then
            for arg in "$@"; do
                [[ "${arg}" == commentsCursor=* ]] && cursor="${arg#commentsCursor=}"
            done
            local page_var="GH_STUB_COMMENTS_${cursor}_OUTPUT"
            [[ -n "${!page_var:-}" ]] && printf '%s\n' "${!page_var}"
            return "${GH_STUB_GRAPHQL_EXIT}"
        fi

        return 0
    }
}


comments_page() {
    jq -cn --argjson nodes "$1" --argjson has_next "$2" --arg cursor "$3" '
        {data:{node:{comments:{
            nodes:$nodes,
            pageInfo:{hasNextPage:$has_next, endCursor:($cursor | if . == "" then null else . end)}
        }}}}
    '
}

comment_node() {
    jq -cn --arg id "$1" --arg dbid "$2" --arg body "$3" '
        {id:$id, fullDatabaseId:$dbid, path:"notes.txt", line:8, startLine:null,
         originalLine:8, originalStartLine:null, body:$body,
         commit:{oid:"headsha"}, originalCommit:{oid:"headsha"},
         url:("https://github.com/O/R/pull/1#discussion_r" + $dbid),
         author:{login:"me"}, replyTo:null, state:"PENDING", outdated:false}
    '
}

basic_thread() {
    jq -cn --arg id "$1" --argjson line "$2" '
        {id:$id, path:"notes.txt", line:$line, startLine:$line,
         originalLine:$line, originalStartLine:null, diffSide:"RIGHT", startDiffSide:null,
         isResolved:false, isOutdated:false, resolvedBy:null, subjectType:"LINE",
         comments:{nodes:[
             {id:("PRRC_" + $id), fullDatabaseId:"1", path:"notes.txt", line:$line,
              startLine:null, originalLine:$line, originalStartLine:null, body:"body",
              commit:{oid:"headsha"}, originalCommit:{oid:"headsha"},
              url:"https://github.com/O/R/pull/1#discussion_r1", author:{login:"me"},
              replyTo:null, state:"SUBMITTED", outdated:false}
         ], pageInfo:{hasNextPage:false, endCursor:"CEND"}}}
    '
}

@test "pr_threads returns normalized pending, multi-line, outdated, and file-level threads" {
    # Fails when pending or file-level threads are omitted or duplicated, thread order changes, or pending comments are lost.
    local nodes='[
      {"id":"PRRT_pending","path":"notes.txt","line":8,"startLine":8,"originalLine":8,"originalStartLine":null,"diffSide":"RIGHT","startDiffSide":null,"isResolved":false,"isOutdated":false,"resolvedBy":null,"subjectType":"LINE","comments":{"nodes":[{"id":"PRRC_pending","fullDatabaseId":"5019260782","path":"notes.txt","line":8,"startLine":null,"originalLine":8,"originalStartLine":null,"body":"pending body","commit":{"oid":"headsha"},"originalCommit":{"oid":"headsha"},"url":"https://github.com/O/R/pull/1#discussion_r5019260782","author":{"login":"me"},"replyTo":null,"state":"PENDING","outdated":false}],"pageInfo":{"hasNextPage":false,"endCursor":"CEND"}}},
      {"id":"PRRT_multi","path":"notes.txt","line":8,"startLine":6,"originalLine":8,"originalStartLine":6,"diffSide":"RIGHT","startDiffSide":"RIGHT","isResolved":true,"isOutdated":false,"resolvedBy":{"login":"octocat"},"subjectType":"LINE","comments":{"nodes":[{"id":"PRRC_multi","fullDatabaseId":"5019271801","path":"notes.txt","line":8,"startLine":6,"originalLine":8,"originalStartLine":6,"body":"range","commit":{"oid":"headsha"},"originalCommit":{"oid":"origsha"},"url":"https://github.com/O/R/pull/1#discussion_r5019271801","author":{"login":"me"},"replyTo":null,"state":"SUBMITTED","outdated":false},{"id":"PRRC_reply","fullDatabaseId":"5019297176","path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"body":"reply","commit":{"oid":"headsha"},"originalCommit":{"oid":"origsha"},"url":"https://github.com/O/R/pull/1#discussion_r5019297176","author":{"login":"me"},"replyTo":{"fullDatabaseId":"5019271801"},"state":"SUBMITTED","outdated":true}],"pageInfo":{"hasNextPage":false,"endCursor":"CEND"}}},
      {"id":"PRRT_old","path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"diffSide":"RIGHT","startDiffSide":null,"isResolved":true,"isOutdated":true,"resolvedBy":{"login":"octocat"},"subjectType":"LINE","comments":{"nodes":[{"id":"PRRC_old","fullDatabaseId":"5019260783","path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"body":"old","commit":{"oid":"origsha"},"originalCommit":{"oid":"origsha"},"url":"https://github.com/O/R/pull/1#discussion_r5019260783","author":{"login":"me"},"replyTo":null,"state":"SUBMITTED","outdated":true}],"pageInfo":{"hasNextPage":false,"endCursor":"CEND"}}},
      {"id":"PRRT_file","path":"README.md","line":null,"startLine":null,"originalLine":null,"originalStartLine":null,"diffSide":"RIGHT","startDiffSide":null,"isResolved":false,"isOutdated":false,"resolvedBy":null,"subjectType":"FILE","comments":{"nodes":[{"id":"PRRC_file","fullDatabaseId":"5019300001","path":"README.md","line":null,"startLine":null,"originalLine":null,"originalStartLine":null,"body":"file thread","commit":{"oid":"headsha"},"originalCommit":{"oid":"headsha"},"url":"https://github.com/O/R/pull/1#discussion_r5019300001","author":{"login":"me"},"replyTo":null,"state":"SUBMITTED","outdated":false}],"pageInfo":{"hasNextPage":false,"endCursor":"CEND"}}}
    ]'
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "${nodes}" false "TEND")

    run tool_pr_threads '{"number": 1}'
    assert_success
    run jq -e '
        length == 4
        and (map(.thread_id) | unique | length) == 4
        and map(.thread_id) == ["PRRT_pending","PRRT_multi","PRRT_old","PRRT_file"]
        and (.[0].comments | map(.comment_id)) == ["5019260782"]
        and (.[0].comments[0].comment_id | type) == "string"
        and .[0].comments[0].state == "PENDING"
        and (.[1].comments | length) == 2
    ' <<< "${output}"
}

@test "pr_threads paginates review thread pages with a cursor" {
    # Fails when a later review-thread page is never requested or page order is lost.
    local first second
    first=$(basic_thread "PRRT_a" 1)
    second=$(basic_thread "PRRT_b" 2)
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${first}]" true "T1")
    GH_STUB_THREADS_T1_OUTPUT=$(threads_page "[${second}]" false "T2")

    run tool_pr_threads '{"number": 1}'
    assert_success
    run jq -e 'length == 2 and .[0].thread_id == "PRRT_a" and .[1].thread_id == "PRRT_b"' <<< "${output}"
    assert_success
    grep -qF "threadsCursor=T1" "${GH_ARGS_FILE}" || fail "Expected page 2 cursor, got: $(cat "${GH_ARGS_FILE}")"
}

@test "pr_threads fetches a thread's remaining comment pages and merges them" {
    # Fails when comments beyond the first page are not requested or merged in order.
    local c1 c2 thread
    c1=$(comment_node "PRRC_1" "11" "first page")
    c2=$(comment_node "PRRC_2" "22" "second page")
    thread=$(jq -cn --argjson c1 "${c1}" '
        {id:"PRRT_paged", path:"notes.txt", line:8, startLine:8, originalLine:8,
         originalStartLine:null, diffSide:"RIGHT", startDiffSide:null, isResolved:false,
         isOutdated:false, resolvedBy:null, subjectType:"LINE",
         comments:{nodes:[$c1], pageInfo:{hasNextPage:true, endCursor:"C1"}}}
    ')
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${thread}]" false "TEND")
    GH_STUB_COMMENTS_C1_OUTPUT=$(comments_page "[${c2}]" false "CEND")

    run tool_pr_threads '{"number": 1}'
    assert_success
    run jq -e 'length == 1 and (. [0].comments | length) == 2
        and .[0].comments[0].body == "first page"
        and .[0].comments[1].body == "second page"
        and .[0].comments[1].comment_id == "22"' <<< "${output}"
    assert_success
    grep -qF "commentsCursor=C1" "${GH_ARGS_FILE}" || fail "Expected comment page cursor, got: $(cat "${GH_ARGS_FILE}")"
}

@test "pr_threads returns a thread larger than the argument size limit complete" {
    # Fails when accumulated JSON is passed to jq as a command argument: jq then never runs and the thread disappears.
    local thread
    thread=$(basic_thread "PRRT_big" 8 | jq -c '.comments.pageInfo = {hasNextPage: true, endCursor: "C1"}')
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${thread}]" false "TEND")
    GH_STUB_COMMENTS_C1_OUTPUT=$(comment_node "PRRC_2" "22" "" \
        | jq -c '.body = "x" * 1200000 | {data:{node:{comments:{nodes:[.], pageInfo:{hasNextPage:false, endCursor:null}}}}}')

    # Not through run: a failure would print megabytes of output.
    local threads="${BATS_TEST_TMPDIR}/threads.json"
    MCP_CALL_TMPDIR="${BATS_TEST_TMPDIR}" tool_pr_threads '{"number": 1}' > "${threads}"

    run jq -c 'map(.comments | map(.body | length))' "${threads}"
    assert_output '[[4,1200000]]'
}

@test "pr_threads fails when the thread connection reaches the 50-page cap" {
    # Fails when pagination silently returns a truncated thread list at the cap.
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[]' true "T1")
    GH_STUB_THREADS_T1_OUTPUT=$(threads_page '[]' true "T1")

    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "50-page limit"
}

@test "pr_threads fails when a thread's comments reach the 50-page cap" {
    # Fails when overflowing comment pages are silently truncated.
    local c1 c2 thread
    c1=$(comment_node "PRRC_1" "11" "first page")
    c2=$(comment_node "PRRC_2" "22" "another page")
    thread=$(jq -cn --argjson c1 "${c1}" '
        {id:"PRRT_paged", path:"notes.txt", line:8, startLine:8, originalLine:8,
         originalStartLine:null, diffSide:"RIGHT", startDiffSide:null, isResolved:false,
         isOutdated:false, resolvedBy:null, subjectType:"LINE",
         comments:{nodes:[$c1], pageInfo:{hasNextPage:true, endCursor:"C1"}}}
    ')
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${thread}]" false "TEND")
    GH_STUB_COMMENTS_C1_OUTPUT=$(comments_page "[${c2}]" true "C1")

    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "50-page limit"
}

@test "pr_threads rejects malformed input before fetching" {
    # Fails when a non-numeric number, invalid jq_filter, or missing repo reaches a gh call.
    GH_DEFAULT_REPO=""
    run tool_pr_threads '{}'
    assert_failure
    assert_output --partial "number is required"
    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "repo is required"
    run tool_pr_threads '{"number": "abc", "repo": "shopware/shopware"}'
    assert_failure
    assert_output --partial "number must be a positive integer"
    run tool_pr_threads '{"number": 1, "repo": "shopware/shopware", "jq_filter": "("}'
    assert_failure
    assert_output --partial "Invalid jq_filter"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}

@test "pr_threads reports malformed review thread responses as tool errors" {
    # Fails when a malformed review-thread page or thread node is accepted as an empty list.
    GH_STUB_THREADS_FIRST_OUTPUT='{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":null,"pageInfo":{"hasNextPage":false}}}}}}'
    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for review threads page 1"

    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[{"id":"PRRT_bad"}]' false "TEND")
    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for a review thread"

    GH_STUB_THREADS_FIRST_OUTPUT='{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[],"pageInfo":{"endCursor":null}}}}}}'
    run tool_pr_threads '{"number": 1}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for review threads page 1"
}

@test "pr_thread_set_resolved resolves a thread and returns the mutation response" {
    # Fails when the resolve mutation omits the thread id or its response is not returned.
    GH_STUB_RESOLVE_OUTPUT='{"data":{"resolveReviewThread":{"thread":{"id":"PRRT_1","isResolved":true}}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true}'
    assert_success
    assert_output --partial '"isResolved":true'
    grep -qF "resolveReviewThread(input: {threadId: \$threadId})" "${GH_ARGS_FILE}" \
        || fail "Expected resolve mutation, got: $(cat "${GH_ARGS_FILE}")"
    grep -qF "threadId=PRRT_1" "${GH_ARGS_FILE}" || fail "Expected thread id argument"
}

@test "pr_thread_set_resolved unresolves a thread" {
    # Fails when resolved false still calls the resolve mutation instead of unresolve.
    GH_STUB_UNRESOLVE_OUTPUT='{"data":{"unresolveReviewThread":{"thread":{"id":"PRRT_1","isResolved":false}}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": false}'
    assert_success
    assert_output --partial '"isResolved":false'
    grep -qF "unresolveReviewThread(input: {threadId: \$threadId})" "${GH_ARGS_FILE}" \
        || fail "Expected unresolve mutation, got: $(cat "${GH_ARGS_FILE}")"
}

@test "pr_thread_set_resolved surfaces GitHub NOT_FOUND" {
    # Fails when a GraphQL error payload is reported as a successful mutation.
    GH_STUB_RESOLVE_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node with the global id of '\''PRRT_missing'\''"}]}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_missing", "resolved": true}'
    assert_failure
    assert_output --partial "NOT_FOUND"
}

@test "pr_thread_set_resolved fails when the returned thread is null" {
    # Fails when a null thread payload counts as success.
    GH_STUB_RESOLVE_OUTPUT='{"data":{"resolveReviewThread":{"thread":null}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true}'
    assert_failure
    assert_output --partial "no thread"
}

@test "pr_thread_set_resolved fails when the returned thread id is null" {
    # Fails when a thread without an id is accepted.
    GH_STUB_RESOLVE_OUTPUT='{"data":{"resolveReviewThread":{"thread":{"id":null,"isResolved":true}}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true}'
    assert_failure
    assert_output --partial "no thread"
}

@test "pr_thread_set_resolved fails when isResolved disagrees with the request" {
    # Fails when a mismatched resolution state is accepted as success.
    GH_STUB_RESOLVE_OUTPUT='{"data":{"resolveReviewThread":{"thread":{"id":"PRRT_1","isResolved":false}}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true}'
    assert_failure
    assert_output --partial "isResolved=false"
}

@test "pr_thread_set_resolved fails when isResolved is missing" {
    # Fails when a thread response without a boolean isResolved is accepted.
    GH_STUB_RESOLVE_OUTPUT='{"data":{"resolveReviewThread":{"thread":{"id":"PRRT_1","isResolved":null}}}}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true}'
    assert_failure
    assert_output --partial "isResolved=null"
}

@test "pr_review_reply with thread_id replies through GraphQL with the pending review id" {
    # Fails when thread_id skips the pending-review preflight, uses REST, or sends the wrong review id.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_pending"}}]}}}}'
    GH_STUB_REPLY_MUTATION_OUTPUT='{"data":{"addPullRequestReviewThreadReply":{"comment":{"id":"PRRC_reply","fullDatabaseId":"99","body":"reply text","url":"https://github.com/O/R/pull/1#discussion_r99","state":"PENDING"}}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text"}'
    assert_success
    assert_output --partial '"id":"PRRC_reply"'
    grep -qF "reviews(states: [PENDING]" "${GH_ARGS_FILE}" || fail "Expected pending-review preflight"
    grep -qF "addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: \$threadId, pullRequestReviewId: \$reviewId, body: \$body})" "${GH_ARGS_FILE}" \
        || fail "Expected reply mutation, got: $(cat "${GH_ARGS_FILE}")"
    grep -qF "reviewId=PRR_pending" "${GH_ARGS_FILE}" || fail "Expected pending review id argument"
    grep -qF "body=reply text" "${GH_ARGS_FILE}" || fail "Expected reply body argument"
    ! grep -qF "/replies" "${GH_ARGS_FILE}" || fail "Expected no REST replies call"
}

@test "pr_review_reply with thread_id fails with the fixed error when no pending review exists" {
    # Fails when thread_id proceeds without a pending review or reports another message.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"SUBMITTED","pullRequestReview":{"id":"PRR_submitted"}}]}}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text"}'
    assert_failure
    assert_output --partial "thread_id requires a pending review thread; use comment_id for submitted threads"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
    ! grep -qF "/replies" "${GH_ARGS_FILE}" || fail "Expected no REST replies call"
}

@test "pr_review_reply with thread_id refuses a thread outside the pending review" {
    # Fails when a submitted thread with a pending review open is mutated through thread_id.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"SUBMITTED","pullRequestReview":{"id":"PRR_submitted"}}]}}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text"}'
    assert_failure
    assert_output --partial "not in your pending review"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}

@test "pr_review_reply with thread_id refuses a thread from another pull request" {
    # Fails when a thread on a different pull request passes the pending-review membership check.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_other","pullRequest":{"id":"PR_2"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_other"}}]}}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_other", "body": "reply text"}'
    assert_failure
    assert_output --partial "not a review thread on pull request 1"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}

@test "pr_review_reply with thread_id fails when the reply mutation returns no comment payload" {
    # Fails when a null reply comment payload counts as success.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_pending"}}]}}}}'
    GH_STUB_REPLY_MUTATION_OUTPUT='{"data":{"addPullRequestReviewThreadReply":{"comment":null}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text"}'
    assert_failure
    assert_output --partial "no comment payload"
}


@test "pr_threads ignores fallback when the thread connection reaches the 50-page cap" {
    # Fails when a capped thread list returns fallback text as success instead of an error.
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[]' true "T1")
    GH_STUB_THREADS_T1_OUTPUT=$(threads_page '[]' true "T1")

    run tool_pr_threads '{"number": 1, "fallback": "truncated"}'
    assert_failure
    assert_output --partial "50-page limit"
    refute_output --partial "truncated"
}

@test "pr_threads returns fallback text when the thread query command fails" {
    # Fails when a failed gh command reports an error instead of the caller's fallback text.
    GH_STUB_GRAPHQL_EXIT=1

    run tool_pr_threads '{"number": 1, "fallback": "threads unavailable"}'
    assert_success
    assert_output "threads unavailable"
}

@test "pr_threads ignores fallback when the thread query returns GraphQL errors with a nonzero gh exit" {
    # Fails when a GraphQL errors payload from a failed gh command returns fallback text as success.
    GH_STUB_THREADS_FIRST_OUTPUT='{"errors":[{"message":"Could not resolve to a Repository"}]}'
    GH_STUB_GRAPHQL_EXIT=1
    GH_STUB_GRAPHQL_STDERR="gh: GraphQL: Could not resolve to a Repository"

    run tool_pr_threads '{"number": 1, "fallback": "threads unavailable"}'
    assert_failure
    assert_output --partial "review threads query failed: GraphQL errors"
    refute_output --partial "threads unavailable"
}

@test "pr_thread_set_resolved ignores fallback when GitHub returns NOT_FOUND" {
    # Fails when a GraphQL NOT_FOUND payload returns fallback text as success.
    GH_STUB_RESOLVE_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node with the global id of '\''PRRT_missing'\''"}]}'

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_missing", "resolved": true, "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fb-text"
}

@test "pr_thread_set_resolved returns fallback text when the mutation command fails" {
    # Fails when a failed gh command reports an error instead of the caller's fallback text.
    GH_STUB_GRAPHQL_EXIT=1

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_1", "resolved": true, "fallback": "fb-text"}'
    assert_success
    assert_output "fb-text"
}

@test "pr_review_reply with thread_id ignores fallback when the preflight returns GraphQL errors" {
    # Fails when a GraphQL NOT_FOUND payload in the preflight returns fallback text as success.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_missing", "body": "reply text", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fb-text"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}

@test "pr_review_reply with thread_id returns fallback text and honors suppress_errors when the preflight command fails" {
    # Fails when a failed gh command in the preflight reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_GRAPHQL_EXIT=1

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text", "fallback": "fb-text"}'
    assert_success
    assert_output "fb-text"

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_reply with thread_id returns fallback text and honors suppress_errors when the reply mutation fails" {
    # Fails when a failed gh command in the reply mutation reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_pending"}}]}}}}'
    GH_STUB_REPLY_MUTATION_EXIT=1

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text", "fallback": "fb-text"}'
    assert_success
    assert_output "fb-text"

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_reply with thread_id ignores fallback when the reply mutation returns GraphQL errors" {
    # Fails when a GraphQL errors payload from the reply mutation returns fallback text as success.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_pending"}}]}}}}'
    GH_STUB_REPLY_MUTATION_OUTPUT='{"errors":[{"message":"Could not add reply"}]}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "pending-thread reply failed"
    refute_output --partial "fb-text"
}


@test "pr_thread_set_resolved ignores fallback when NOT_FOUND arrives with a nonzero gh exit" {
    # Fails when a GraphQL NOT_FOUND on a failed gh command returns fallback text as success.
    GH_STUB_RESOLVE_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node with the global id of '\''PRRT_missing'\''"}]}'
    GH_STUB_GRAPHQL_EXIT=1
    GH_STUB_GRAPHQL_STDERR="gh: GraphQL: Could not resolve to a node"

    run tool_pr_thread_set_resolved '{"thread_id": "PRRT_missing", "resolved": true, "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    assert_output --partial "GraphQL errors"
    refute_output --partial "fb-text"
}

@test "pr_review_reply with thread_id ignores fallback when the preflight returns GraphQL errors with a nonzero gh exit" {
    # Fails when a GraphQL error from gh on a nonzero exit in the preflight returns fallback text as success.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'
    GH_STUB_GRAPHQL_EXIT=1
    GH_STUB_GRAPHQL_STDERR="gh: GraphQL: Could not resolve to a node"

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_missing", "body": "reply text", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    assert_output --partial "GraphQL errors"
    refute_output --partial "fb-text"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}

@test "pr_review_reply with thread_id reports a missing pull request instead of a pending-review remedy" {
    # Fails when a null pullRequest is reported as needing comment_id for submitted threads.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":null},"node":{"id":"PRRT_1","pullRequest":{"id":"PR_1"},"comments":{"nodes":[{"state":"PENDING","pullRequestReview":{"id":"PRR_pending"}}]}}}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_1", "body": "reply text"}'
    assert_failure
    assert_output --partial "pull request 1 was not found in shopware/shopware"
    refute_output --partial "comment_id"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}

@test "pr_review_reply with thread_id reports an unknown thread id instead of an absent pending review" {
    # Fails when an unknown thread node is reported as a missing pending review.
    GH_STUB_REPLY_PREFLIGHT_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","reviews":{"nodes":[{"id":"PRR_pending"}]}}},"node":null}}'

    run tool_pr_review_reply '{"number": 1, "thread_id": "PRRT_missing", "body": "reply text"}'
    assert_failure
    assert_output --partial "thread_id PRRT_missing was not found or is not a review thread"
    ! grep -qF "addPullRequestReviewThreadReply" "${GH_ARGS_FILE}" || fail "Expected no reply mutation"
}
