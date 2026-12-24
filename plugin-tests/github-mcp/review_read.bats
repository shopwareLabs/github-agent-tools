#!/usr/bin/env bats
# bats file_tags=github-mcp,review-read
# Tests for the pr_review_view read tool
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/review_fixtures'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    MCP_CALL_TMPDIR="${BATS_TEST_TMPDIR}"
    export MCP_CALL_TMPDIR
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/graphql.sh"
    source "${GH_LIB_DIR}/review_json.sh"
    source "${GH_LIB_DIR}/threads.sh"
    source "${GH_LIB_DIR}/review_read.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    : > "${GH_ARGS_FILE}"

    GH_STUB_SINGLE_REVIEW_OUTPUT=""
    GH_STUB_SINGLE_REVIEW_EXIT=0
    GH_STUB_PAGES_JSON='[[]]'
    GH_STUB_COMMENTS_OUTPUT=""
    GH_STUB_COMMENTS_EXIT=0
    GH_STUB_COMMENTS_MODE=""
    GH_STUB_PENDING_REVIEW_OUTPUT=""
    GH_STUB_PENDING_REVIEW_EXIT=0
    GH_STUB_PENDING_REVIEW_STDERR=""
    GH_STUB_THREADS_FIRST_OUTPUT=""
    GH_STUB_THREADS_EXIT=0

    gh() {
        printf '%s\n' "$*" >> "${GH_ARGS_FILE}"

        if [[ "$*" == *"reviews(states: [PENDING]"* ]]; then
            [[ -z "${GH_STUB_PENDING_REVIEW_STDERR}" ]] || printf '%s\n' "${GH_STUB_PENDING_REVIEW_STDERR}" >&2
            [[ -n "${GH_STUB_PENDING_REVIEW_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_PENDING_REVIEW_OUTPUT}"
            return "${GH_STUB_PENDING_REVIEW_EXIT}"
        fi

        if [[ "$*" == *"reviewThreads(first: 100"* ]]; then
            [[ -n "${GH_STUB_THREADS_FIRST_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_THREADS_FIRST_OUTPUT}"
            return "${GH_STUB_THREADS_EXIT}"
        fi

        # shellcheck disable=SC2016  # literal GraphQL text, not a shell variable
        if [[ "$*" == *'node(id: $threadId)'* ]]; then
            return "${GH_STUB_THREADS_EXIT}"
        fi

        if [[ "$*" == *"api repos/shopware/shopware/pulls/"*"/comments?per_page=100&page="* ]]; then
            if [[ "${GH_STUB_COMMENTS_EXIT}" -ne 0 ]]; then
                [[ -z "${GH_STUB_COMMENTS_OUTPUT}" ]] || printf '%s\n' "${GH_STUB_COMMENTS_OUTPUT}"
                return "${GH_STUB_COMMENTS_EXIT}"
            fi
            if [[ -n "${GH_STUB_COMMENTS_OUTPUT}" ]]; then
                printf '%s\n' "${GH_STUB_COMMENTS_OUTPUT}"
                return 0
            fi
            if [[ "${GH_STUB_COMMENTS_MODE}" == "full50" ]]; then
                jq -cn '[range(1;101) | {id: .}]'
                return 0
            fi
            local arg page=""
            for arg in "$@"; do
                [[ "${arg}" == *page=* ]] && page="${arg##*page=}"
            done
            jq -c --argjson p "${page}" '.[$p - 1] // []' <<< "${GH_STUB_PAGES_JSON}"
            return 0
        fi

        if [[ "$*" == *"api repos/shopware/shopware/pulls/"*"/reviews/"* ]]; then
            [[ -n "${GH_STUB_SINGLE_REVIEW_OUTPUT}" ]] && printf '%s\n' "${GH_STUB_SINGLE_REVIEW_OUTPUT}"
            return "${GH_STUB_SINGLE_REVIEW_EXIT}"
        fi

        printf 'unexpected gh call: %s\n' "$*" >&2
        return 1
    }
}


@test "pr_review_view reads the pending review from GraphQL with only PENDING comments" {
    # Fails when the pending read drops the state filter, skips reviewThreads, loses anchor fields, or keeps numeric ids as numbers.
    local submitted pending multi thread1 thread2
    submitted=$(pending_comment_json "PRRC_submitted" "5019260781" 8 "submitted body" \
        | jq -c '.state = "SUBMITTED"')
    pending=$(pending_comment_json "PRRC_pending" "5019260782" 8 "pending body")
    multi=$(pending_comment_json "PRRC_multi" "5019271801" 8 "range pending" 6)
    thread1=$(pending_thread_json "PRRT_pending" "[${submitted},${pending}]" 8 null "")
    thread2=$(pending_thread_json "PRRT_multi" "[${multi}]" 8 6 "RIGHT")
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "pending body")
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${thread1},${thread2}]" false "TEND")

    run tool_pr_review_view '{"number": 42}'
    assert_success
    run jq -e '
        (keys == ["author","body","comments","commit_id","id","review_id","state","url"])
        and (.review_id | type) == "string"
        and .state == "PENDING"
        and (.comments | length) == 2
        and (.comments | map(.comment_id) | unique) == ["5019260782","5019271801"]
        and (.comments[0] | keys == ["author","body","comment_id","commit_id","id","in_reply_to_id","line","original_commit_id","original_line","original_start_line","outdated","path","side","start_line","start_side","state","url"])
        and (.comments[0].comment_id | type) == "string"
        and .comments[0].state == "PENDING"
        and .comments[0].outdated == false
    ' <<< "${output}"
    assert_success
    grep -qF "reviews(states: [PENDING]" "${GH_ARGS_FILE}" || fail "Expected pending review GraphQL query"
    grep -qF "reviewThreads(first: 100" "${GH_ARGS_FILE}" || fail "Expected reviewThreads query"
    ! grep -qF "/pulls/42/reviews/" "${GH_ARGS_FILE}" || fail "Expected no REST review call"
    ! grep -qF "comments?per_page=100" "${GH_ARGS_FILE}" || fail "Expected no REST comments call"
}

@test "pr_review_view reports an empty body for a bodyless pending review without comments" {
    # Fails when an empty body turns into null or a comment-free pending review errors.
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "")
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[]' false "TEND")

    run tool_pr_review_view '{"number": 42}'
    assert_success
    run jq -e '.body == "" and .comments == []' <<< "${output}"
    assert_success
}

@test "pr_review_view fails when no pending review exists, even with fallback" {
    # Fails when an absent pending review is reported as an empty review, still queries threads, or returns fallback text.
    GH_STUB_PENDING_REVIEW_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","headRefOid":"0123456789abcdef0123456789abcdef01234567","reviews":{"nodes":[]}}}}}'

    run tool_pr_review_view '{"number": 42}'
    assert_failure
    assert_output --partial "no pending review found for pull request 42"
    run tool_pr_review_view '{"number": 42, "fallback": "fallback text"}'
    assert_failure
    assert_output --partial "no pending review found for pull request 42"
    refute_output --partial "fallback text"
    ! grep -qF "reviewThreads" "${GH_ARGS_FILE}" || fail "Expected no reviewThreads query"
}

@test "pr_review_view fails on a malformed pending review response even with fallback" {
    # Fails when a malformed pending-review response is not reported as an unexpected response.
    GH_STUB_PENDING_REVIEW_OUTPUT='{"data":{"repository":{"pullRequest":{"id":"PR_1","headRefOid":"0123456789abcdef0123456789abcdef01234567","reviews":{"nodes":"nope"}}}}}'

    run tool_pr_review_view '{"number": 42, "fallback": "fallback text"}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for the pending reviews"
    refute_output --partial "fallback text"
}

@test "pr_review_view returns fallback text and honors suppress_errors when the pending review lookup fails" {
    # Fails when a failed gh command reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_PENDING_REVIEW_EXIT=1
    GH_STUB_PENDING_REVIEW_OUTPUT="gh: Bad credentials"

    run tool_pr_review_view '{"number": 42, "fallback": "no review"}'
    assert_success
    assert_output "no review"

    run tool_pr_review_view '{"number": 42, "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_view with review_id reads a submitted review and paginated PR-wide comments filtered by review id" {
    # Fails when submitted comments use the review-scoped endpoint, ignore review_id filtering, stop at page 1, or keep numeric ids.
    local other99 other2 match1 match2 page1 page2
    other99=$(jq -cn '[range(1;100) | . as $i | {
        id:$i, node_id:("PRRC_other" + ($i | tostring)), path:"other.txt", line:1,
        start_line:null, side:"RIGHT", start_side:null, original_line:1,
        original_start_line:null, body:"other", commit_id:"headsha",
        original_commit_id:"origsha", html_url:"https://github.com/O/R/pull/1#discussion_r1",
        user:{login:"someone"}, in_reply_to_id:null, pull_request_review_id:88}]')
    other2='{"id":999,"node_id":"PRRC_otherpage2","path":"other.txt","line":1,"start_line":null,"side":"RIGHT","start_side":null,"original_line":1,"original_start_line":null,"body":"other page 2","commit_id":"headsha","original_commit_id":"origsha","html_url":"https://github.com/O/R/pull/1#discussion_r1","user":{"login":"someone"},"in_reply_to_id":null,"pull_request_review_id":88}'
    match1='{"id":5019271801,"node_id":"PRRC_match1","path":"src/app.php","line":8,"start_line":6,"side":"RIGHT","start_side":"RIGHT","original_line":8,"original_start_line":6,"body":"submitted comment","commit_id":"headsha","original_commit_id":"origsha","html_url":"https://github.com/O/R/pull/1#discussion_r5019271801","user":{"login":"me"},"in_reply_to_id":null,"pull_request_review_id":6462632635}'
    match2='{"id":5019297176,"node_id":"PRRC_match2","path":"src/app.php","line":null,"start_line":null,"side":"RIGHT","start_side":null,"original_line":2,"original_start_line":null,"body":"reply","commit_id":"origsha","original_commit_id":"origsha","html_url":"https://github.com/O/R/pull/1#discussion_r5019297176","user":{"login":"me"},"in_reply_to_id":5019271801,"pull_request_review_id":6462632635}'
    page1=$(jq -cn --argjson match "${match1}" --argjson other "${other99}" '[ $match ] + $other')
    page2=$(jq -cn --argjson match "${match2}" --argjson other "${other2}" '[ $match, $other ]')
    GH_STUB_PAGES_JSON=$(jq -cn --argjson p1 "${page1}" --argjson p2 "${page2}" '[$p1, $p2]')
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted body","commit_id":"headsha","html_url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","user":{"login":"me"}}'

    run tool_pr_review_view '{"number": 42, "review_id": 6462632635}'
    assert_success
    run jq -e '
        (keys == ["author","body","comments","commit_id","id","review_id","state","url"])
        and .review_id == "6462632635"
        and .id == "PRR_submitted"
        and .state == "COMMENTED"
        and .body == "submitted body"
        and .commit_id == "headsha"
        and .url == "https://github.com/O/R/pull/1#pullrequestreview-6462632635"
        and .author == "me"
        and (.comments | length) == 2
        and (.comments[0] | keys == ["author","body","comment_id","commit_id","id","in_reply_to_id","line","original_commit_id","original_line","original_start_line","outdated","path","side","start_line","start_side","state","url"])
        and .comments[0].comment_id == "5019271801"
        and (.comments[0].comment_id | type) == "string"
        and .comments[0].id == "PRRC_match1"
        and .comments[0].path == "src/app.php"
        and .comments[0].line == 8
        and .comments[0].start_line == 6
        and .comments[0].original_line == 8
        and .comments[0].original_start_line == 6
        and .comments[0].side == "RIGHT"
        and .comments[0].start_side == "RIGHT"
        and .comments[0].body == "submitted comment"
        and .comments[0].commit_id == "headsha"
        and .comments[0].original_commit_id == "origsha"
        and .comments[0].url == "https://github.com/O/R/pull/1#discussion_r5019271801"
        and .comments[0].author == "me"
        and .comments[0].in_reply_to_id == null
        and .comments[0].state == null
        and .comments[0].outdated == null
        and .comments[1].comment_id == "5019297176"
        and .comments[1].line == null
        and .comments[1].original_line == 2
        and .comments[1].in_reply_to_id == "5019271801"
        and (.comments[1].in_reply_to_id | type) == "string"
        and .comments[1].body == "reply"
    ' <<< "${output}"
    assert_success
    grep -qF "api repos/shopware/shopware/pulls/42/reviews/6462632635" "${GH_ARGS_FILE}" || fail "Expected PR-scoped review lookup"
    ! grep -qF "reviews/6462632635/comments" "${GH_ARGS_FILE}" || fail "Expected no review-scoped comments call"
    grep -qF "comments?per_page=100&page=2" "${GH_ARGS_FILE}" || fail "Expected second comments page"
    ! grep -qF "page=3" "${GH_ARGS_FILE}" || fail "Expected pagination to stop on a short page"
    ! grep -qF "reviews(states: [PENDING]" "${GH_ARGS_FILE}" || fail "Expected no GraphQL pending lookup"
}

@test "pr_review_view with a pending review_id reads its comments through reviewThreads" {
    # Fails when a pending review_id falls into the submitted REST comments path.
    local submitted pending thread
    submitted=$(pending_comment_json "PRRC_submitted" "5019260781" 8 "submitted body" \
        | jq -c '.state = "SUBMITTED"')
    pending=$(pending_comment_json "PRRC_pending" "5019260782" 8 "pending body")
    thread=$(pending_thread_json "PRRT_pending" "[${submitted},${pending}]" 8 null "")
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"pending body","commit_id":"headsha","html_url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","user":{"login":"me"}}'
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page "[${thread}]" false "TEND")

    run tool_pr_review_view '{"number": 42, "review_id": 6462632635}'
    assert_success
    run jq -e '.state == "PENDING" and (.comments | length) == 1 and .comments[0].comment_id == "5019260782" and .comments[0].state == "PENDING"' <<< "${output}"
    assert_success
    grep -qF "api repos/shopware/shopware/pulls/42/reviews/6462632635" "${GH_ARGS_FILE}" || fail "Expected PR-scoped review lookup"
    grep -qF "reviewThreads(first: 100" "${GH_ARGS_FILE}" || fail "Expected reviewThreads query"
    ! grep -qF "comments?per_page=100" "${GH_ARGS_FILE}" || fail "Expected no PR-wide comments call"
}

@test "pr_review_view fails for an unknown or wrong-pull-request review_id" {
    # Fails when the review lookup is not PR-scoped, a 404 is reported as a review, a fallback is ignored, or suppress_errors leaks error text.
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"message":"Not Found"}'
    GH_STUB_SINGLE_REVIEW_EXIT=1

    run tool_pr_review_view '{"number": 42, "review_id": 999}'
    assert_failure
    assert_output --partial "reading review 999 on pull request 42 failed"
    grep -qF "api repos/shopware/shopware/pulls/42/reviews/999" "${GH_ARGS_FILE}" || fail "Expected PR-scoped review lookup"
    ! grep -qF "comments?per_page=100" "${GH_ARGS_FILE}" || fail "Expected no comments call after a failed review lookup"
    ! grep -qF "reviewThreads" "${GH_ARGS_FILE}" || fail "Expected no GraphQL call after a failed review lookup"

    run tool_pr_review_view '{"number": 42, "review_id": 999, "fallback": "no review"}'
    assert_success
    assert_output "no review"

    run tool_pr_review_view '{"number": 42, "review_id": 999, "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_view fails when PR-wide review comment pagination reaches the 50-page cap" {
    # Fails when a full page at the cap silently truncates the comment list.
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted body","commit_id":"headsha","html_url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","user":{"login":"me"}}'
    GH_STUB_COMMENTS_MODE="full50"

    run tool_pr_review_view '{"number": 42, "review_id": 6462632635}'
    assert_failure
    assert_output --partial "50-page limit"
    run tool_pr_review_view '{"number": 42, "review_id": 6462632635, "fallback": "fallback text"}'
    assert_failure
    assert_output --partial "50-page limit"
    refute_output --partial "fallback text"
    grep -qF "page=50" "${GH_ARGS_FILE}" || fail "Expected the loop to reach page 50"
    ! grep -qF "page=51" "${GH_ARGS_FILE}" || fail "Expected no request beyond the 50-page cap"
}

@test "pr_review_view returns fallback text and honors suppress_errors when a PR-wide comment page fetch fails" {
    # Fails when a failed gh page fetch reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted body","commit_id":"headsha","html_url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","user":{"login":"me"}}'
    GH_STUB_COMMENTS_EXIT=1
    GH_STUB_COMMENTS_OUTPUT="gh: Server Error"

    run tool_pr_review_view '{"number": 42, "review_id": 6462632635, "fallback": "comments unavailable"}'
    assert_success
    assert_output "comments unavailable"

    run tool_pr_review_view '{"number": 42, "review_id": 6462632635, "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_view rejects malformed input before fetching" {
    # Fails when a missing number, non-numeric review_id, or missing repo reaches a gh call.
    GH_DEFAULT_REPO=""
    run tool_pr_review_view '{}'
    assert_failure
    assert_output --partial "number is required"
    run tool_pr_review_view '{"number": 42, "review_id": "abc"}'
    assert_failure
    assert_output --partial "review_id must be a positive integer"
    run tool_pr_review_view '{"number": 42}'
    assert_failure
    assert_output --partial "repo is required"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}

@test "pr_review_view returns fallback text and honors suppress_errors when the pending review comment fetch command fails" {
    # Fails when a failed gh command on the pending thread query reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "pending body")
    GH_STUB_THREADS_EXIT=1

    run tool_pr_review_view '{"number": 42, "fallback": "comments unavailable"}'
    assert_success
    assert_output "comments unavailable"

    run tool_pr_review_view '{"number": 42, "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_view ignores fallback when pending review thread pagination reaches the 50-page cap" {
    # Fails when a capped pending thread list returns fallback text as success instead of an error.
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "pending body")
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[]' true "T1")

    run tool_pr_review_view '{"number": 42, "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "50-page limit"
    refute_output --partial "fb-text"
}

@test "pr_review_view ignores fallback when the pending review query returns GraphQL errors" {
    # Fails when a GraphQL NOT_FOUND payload returns fallback text as success.
    GH_STUB_PENDING_REVIEW_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'

    run tool_pr_review_view '{"number": 42, "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fb-text"
    ! grep -qF "reviewThreads" "${GH_ARGS_FILE}" || fail "Expected no reviewThreads query"
}


@test "pr_review_view ignores fallback when the pending review query returns GraphQL errors with a nonzero gh exit" {
    # Fails when a GraphQL NOT_FOUND payload from gh on a nonzero exit returns fallback text as success.
    GH_STUB_PENDING_REVIEW_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'
    GH_STUB_PENDING_REVIEW_EXIT=1
    GH_STUB_PENDING_REVIEW_STDERR="gh: GraphQL: Could not resolve to a node"

    run tool_pr_review_view '{"number": 42, "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fb-text"
    ! grep -qF "reviewThreads" "${GH_ARGS_FILE}" || fail "Expected no reviewThreads query"
}

@test "pr_review_view returns a pending review larger than the argument size limit complete" {
    # Fails when the normalized pending review is passed to jq as a command argument: jq never runs and the review disappears.
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "" \
        | jq -c '.data.repository.pullRequest.reviews.nodes[0].body = "x" * 1200000')
    GH_STUB_THREADS_FIRST_OUTPUT=$(threads_page '[]' false "TEND")

    # Not through run: output carries the oversized review body.
    local review="${BATS_TEST_TMPDIR}/review.json"
    tool_pr_review_view '{"number": 42}' > "${review}"

    run jq -c '[.review_id, (.body | length), .comments]' "${review}"
    assert_output '["6462632635",1200000,[]]'
}

@test "pr_review_view returns a pending comment larger than the argument size limit complete" {
    # Fails when accumulated pending comments are passed to jq as a command argument: jq never runs and the review comes back empty.
    local comment thread
    comment=$(pending_comment_json "PRRC_big" "5019260782" 8 "" | jq -c '.body = "x" * 1200000')
    thread=$(pending_thread_json "PRRT_big" "[]" 8 null "")
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "6462632635" "pending body")
    GH_STUB_THREADS_FIRST_OUTPUT=$(jq -cs '
        .[0] + {comments: {nodes: [.[1]], pageInfo: {hasNextPage: false, endCursor: null}}}
        | {data: {repository: {pullRequest: {reviewThreads: {nodes: [.], pageInfo: {hasNextPage: false, endCursor: "TEND"}}}}}}
    ' <<< "${thread}"$'\n'"${comment}")

    # Not through run: output carries the oversized comment body.
    local review="${BATS_TEST_TMPDIR}/review.json"
    tool_pr_review_view '{"number": 42}' > "${review}"

    run jq -c '[.review_id, (.comments | map(.body | length))]' "${review}"
    assert_output '["6462632635",[1200000]]'
}

@test "pr_review_view returns a submitted comments page larger than the argument size limit complete" {
    # Fails when one comments page is passed to jq as a command argument: jq never runs and the comments come back empty.
    GH_STUB_SINGLE_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted body","commit_id":"headsha","html_url":"https://github.com/O/R/pull/1#pullrequestreview-6462632635","user":{"login":"me"}}'
    GH_STUB_PAGES_JSON=$(jq -cn '
        [[range(1; 41) | . as $i | {
            id: $i, node_id: ("PRRC_" + ($i | tostring)), path: "src/app.php",
            line: 1, start_line: null, side: "RIGHT", start_side: null,
            original_line: 1, original_start_line: null,
            body: ("x" * 32000), commit_id: "headsha", original_commit_id: "origsha",
            html_url: "https://github.com/O/R/pull/1#discussion_r1",
            user: {login: "me"}, in_reply_to_id: null,
            pull_request_review_id: 6462632635
        }]]')

    # Not through run: output carries the oversized comments.
    local review="${BATS_TEST_TMPDIR}/review.json"
    tool_pr_review_view '{"number": 42, "review_id": 6462632635}' > "${review}"

    run jq -c '[.review_id, (.comments | length), (.comments | map(.body | length) | unique)]' "${review}"
    assert_output '["6462632635",40,[32000]]'
}
