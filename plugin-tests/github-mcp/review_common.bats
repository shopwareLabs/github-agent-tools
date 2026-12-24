#!/usr/bin/env bats
# bats file_tags=github-mcp,review-common
# Tests for shared review JSON normalizers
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

    GH_STUB_PENDING_REVIEW_OUTPUT=""
    gh() {
        [[ -z "${GH_STUB_PENDING_REVIEW_OUTPUT}" ]] || printf '%s\n' "${GH_STUB_PENDING_REVIEW_OUTPUT}"
        return 0
    }
}

normalize_rest_review_comment() {
    printf '%s' "$1" | _gh_normalize_rest_review_comment
}

normalize_graphql_thread() {
    printf '%s' "$1" | _gh_normalize_graphql_review_thread
}



@test "REST review comment normalizes anchors, ids, and user into one shape" {
    # Fails when a field is renamed or dropped from the REST comment mapping, or a database id stays numeric.
    local input='{"id":5019271801,"node_id":"PRRC_kwDOWdesYM8AAAABKywCeQ","path":"notes.txt","line":8,"start_line":6,"side":"RIGHT","start_side":"RIGHT","original_line":8,"original_start_line":6,"body":"multiline comment","commit_id":"ae338f6bb67db8211a2b5ad2c82de8d1dd9d3512","original_commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e","html_url":"https://github.com/O/R/pull/1#discussion_r5019271801","user":{"login":"SpiGAndromeda"},"in_reply_to_id":null}'
    run normalize_rest_review_comment "${input}"
    assert_success
    local normalized="${output}"
    run jq -e '. == {
        "comment_id":"5019271801",
        "id":"PRRC_kwDOWdesYM8AAAABKywCeQ",
        "path":"notes.txt",
        "line":8,
        "start_line":6,
        "original_line":8,
        "original_start_line":6,
        "side":"RIGHT",
        "start_side":"RIGHT",
        "body":"multiline comment",
        "commit_id":"ae338f6bb67db8211a2b5ad2c82de8d1dd9d3512",
        "original_commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e",
        "url":"https://github.com/O/R/pull/1#discussion_r5019271801",
        "author":"SpiGAndromeda",
        "in_reply_to_id":null,
        "state":null,
        "outdated":null
    }' <<< "${normalized}"
    assert_success
}

@test "REST reply normalizes its in_reply_to_id as a string and keeps null anchors" {
    # Fails when in_reply_to_id stays numeric or a null line turns into 0.
    local input='{"id":5019297176,"node_id":"PRRC_kwDOWdesYM8AAAABKyxlmA","path":"notes.txt","line":null,"start_line":null,"side":"RIGHT","start_side":null,"original_line":2,"original_start_line":null,"body":"reply","commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e","original_commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e","html_url":"https://github.com/O/R/pull/1#discussion_r5019297176","user":{"login":"SpiGAndromeda"},"in_reply_to_id":5019260782}'
    run normalize_rest_review_comment "${input}"
    assert_success
    local normalized="${output}"
    run jq -e '.in_reply_to_id == "5019260782" and .line == null and .start_line == null and .start_side == null and .author == "SpiGAndromeda"' <<< "${normalized}"
    assert_success
}

@test "single-line GraphQL thread normalizes startLine quirk to null and keeps false state" {
    # Fails when startLine equal to line leaks as start_line or startDiffSide leaks as start_side, a false boolean becomes null, or thread sides do not reach comments.
    local input='{"id":"PRRT_kwDOWdesYM7HoakJ","isResolved":false,"isOutdated":false,"path":"notes.txt","line":2,"startLine":2,"originalLine":2,"originalStartLine":null,"diffSide":"RIGHT","startDiffSide":"RIGHT","subjectType":"LINE","resolvedBy":null,"comments":{"nodes":[{"id":"PRRC_kwDOWdesYM8AAAABKyvXbg","fullDatabaseId":"5019260782","body":"one comment","state":"PENDING","url":"https://github.com/O/R/pull/1#discussion_r5019260782","outdated":false,"replyTo":null,"commit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"originalCommit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"path":"notes.txt","line":2,"startLine":null,"originalLine":2,"originalStartLine":null,"author":{"login":"SpiGAndromeda"}}]}}'
    run normalize_graphql_thread "${input}"
    assert_success
    local normalized="${output}"
    run jq -e '. == {
        "thread_id":"PRRT_kwDOWdesYM7HoakJ",
        "path":"notes.txt",
        "line":2,
        "start_line":null,
        "original_line":2,
        "original_start_line":null,
        "side":"RIGHT",
        "start_side":null,
        "is_resolved":false,
        "is_outdated":false,
        "resolved_by":null,
        "subject_type":"LINE",
        "comments":[{
            "comment_id":"5019260782",
            "id":"PRRC_kwDOWdesYM8AAAABKyvXbg",
            "path":"notes.txt",
            "line":2,
            "start_line":null,
            "original_line":2,
            "original_start_line":null,
            "side":"RIGHT",
            "start_side":null,
            "body":"one comment",
            "commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e",
            "original_commit_id":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e",
            "url":"https://github.com/O/R/pull/1#discussion_r5019260782",
            "author":"SpiGAndromeda",
            "in_reply_to_id":null,
            "state":"PENDING",
            "outdated":false
        }]
    }' <<< "${normalized}"
    assert_success
}

@test "multi-line GraphQL thread keeps its range, side, and reply link" {
    # Fails when startLine/startDiffSide are dropped from the thread or reply anchor leaks onto a reply.
    local input='{"id":"PRRT_kwDOWdesYM7HoWTS","isResolved":true,"isOutdated":false,"path":"notes.txt","line":8,"startLine":6,"originalLine":8,"originalStartLine":6,"diffSide":"RIGHT","startDiffSide":"RIGHT","subjectType":"LINE","resolvedBy":{"login":"SpiGAndromeda"},"comments":{"nodes":[{"id":"PRRC_kwDOWdesYM8AAAABKywCeQ","fullDatabaseId":"5019271801","body":"range comment","state":"SUBMITTED","url":"https://github.com/O/R/pull/1#discussion_r5019271801","outdated":false,"replyTo":null,"commit":{"oid":"ae338f6bb67db8211a2b5ad2c82de8d1dd9d3512"},"originalCommit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"path":"notes.txt","line":8,"startLine":6,"originalLine":8,"originalStartLine":6,"author":{"login":"SpiGAndromeda"}},{"id":"PRRC_kwDOWdesYM8AAAABKyxlmA","fullDatabaseId":"5019297176","body":"reply","state":"SUBMITTED","url":"https://github.com/O/R/pull/1#discussion_r5019297176","outdated":true,"replyTo":{"fullDatabaseId":"5019271801"},"commit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"originalCommit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"author":{"login":"SpiGAndromeda"}}]}}'
    run normalize_graphql_thread "${input}"
    assert_success
    local normalized="${output}"
    run jq -e '.start_line == 6 and .side == "RIGHT" and .start_side == "RIGHT" and .is_resolved == true and .resolved_by == "SpiGAndromeda" and .comments[0].start_line == 6 and .comments[0].start_side == "RIGHT" and .comments[1].start_line == null and .comments[1].start_side == null and .comments[1].line == null and .comments[1].in_reply_to_id == "5019271801" and .comments[1].outdated == true' <<< "${normalized}"
    assert_success
}

@test "outdated GraphQL thread keeps original lines when current lines are null" {
    # Fails when a null current line falls back to originalLine or an outdated flag is lost.
    local input='{"id":"PRRT_kwDOWdesYM7HoUuE","isResolved":true,"isOutdated":true,"path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"diffSide":"RIGHT","startDiffSide":null,"subjectType":"LINE","resolvedBy":{"login":"SpiGAndromeda"},"comments":{"nodes":[{"id":"PRRC_kwDOWdesYM8AAAABKyvXbg","fullDatabaseId":"5019260782","body":"outdated comment","state":"SUBMITTED","url":"https://github.com/O/R/pull/1#discussion_r5019260782","outdated":true,"replyTo":null,"commit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"originalCommit":{"oid":"dc11cab7058ec3f71466306c4ffa82e5ea94e44e"},"path":"notes.txt","line":null,"startLine":null,"originalLine":2,"originalStartLine":null,"author":{"login":"SpiGAndromeda"}}]}}'
    run normalize_graphql_thread "${input}"
    assert_success
    local normalized="${output}"
    run jq -e '.is_outdated == true and .line == null and .original_line == 2 and .comments[0].line == null and .comments[0].original_line == 2 and .comments[0].outdated == true' <<< "${normalized}"
    assert_success
}

@test "reviews larger than the argument size limit normalize complete" {
    # Fails when accumulated JSON is passed to jq as a command argument: jq then never runs and the list disappears.
    local raw
    raw=$(jq -cn '[
        {id: 201, node_id: "PRR_1", state: "APPROVED", body: ("x" * 1200000), commit_id: "c1", html_url: "https://github.com/O/R/pull/1#pullrequestreview-201", user: {login: "a"}},
        {id: 203, node_id: "PRR_3", state: "COMMENTED", body: "ship it", commit_id: "c2", html_url: "https://github.com/O/R/pull/1#pullrequestreview-203", user: {login: "b"}}
    ]')
    local normalized_reviews
    _gh_normalize_array normalized_reviews "${raw}" _gh_normalize_rest_review
    run jq -c 'map(.body | length)' <<< "${normalized_reviews}"
    assert_output '[1200000,7]'
}

@test "pending review lookup larger than the argument size limit keeps its review complete" {
    # Fails when the normalized review is passed to jq as a command argument: jq then never runs and the lookup disappears.
    GH_STUB_PENDING_REVIEW_OUTPUT=$(pending_review_response "1" "" | jq -c '.data.repository.pullRequest.reviews.nodes[0].body = "x" * 1200000')
    local lookup
    _gh_pending_review_fetch lookup "shopware/shopware" 42
    run jq -c '[.pull_request_id, .head_ref_oid, .review.review_id, (.review.body | length)]' <<< "${lookup}"
    assert_output '["PR_1","0123456789abcdef0123456789abcdef01234567","1",1200000]'
}
