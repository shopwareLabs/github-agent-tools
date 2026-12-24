#!/usr/bin/env bats
# bats file_tags=github-mcp,review-draft
# Tests for pr_review_draft, pr_review_delete, and the pr_review_submit pending path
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
    source "${GH_LIB_DIR}/pr_anchors.sh"
    source "${GH_LIB_DIR}/review_write.sh"
    source "${GH_LIB_DIR}/threads.sh"
    source "${GH_LIB_DIR}/review_draft.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    GH_ARGV_FILE="${BATS_TEST_TMPDIR}/gh_argv_lines"
    GH_STDIN_FILE="${BATS_TEST_TMPDIR}/gh_stdin"
    : > "${GH_ARGS_FILE}"
    : > "${GH_ARGV_FILE}"
    : > "${GH_STDIN_FILE}"

    PENDING_COUNT_FILE="${BATS_TEST_TMPDIR}/pending_calls"
    THREADS_COUNT_FILE="${BATS_TEST_TMPDIR}/threads_calls"
    printf '0\n' > "${PENDING_COUNT_FILE}"
    printf '0\n' > "${THREADS_COUNT_FILE}"

    GH_STUB_HEAD_SHA="0123456789abcdef0123456789abcdef01234567"
    GH_STUB_FILES_OUTPUT='[{"filename":"notes.txt","patch":"@@ -1,10 +1,10 @@\n a\n b\n c\n d\n e\n f\n g\n h\n i\n j"}]'
    GH_STUB_HEAD_OUTPUT=""
    GH_STUB_HEAD_EXIT=0
    GH_STUB_HEAD_STDERR=""
    GH_STUB_FILES_EXIT=0
    GH_STUB_FILES_STDERR=""
    GH_STUB_PENDING_EMPTY='{"data":{"repository":{"pullRequest":{"id":"PR_1","headRefOid":"0123456789abcdef0123456789abcdef01234567","reviews":{"nodes":[]}}}}}'
    GH_STUB_PENDING_OUTPUT=""
    GH_STUB_PENDING_FROM_CALL=1
    GH_STUB_PENDING_FINAL_OUTPUT=""
    GH_STUB_PENDING_FINAL_FROM_CALL=2
    GH_STUB_PENDING_EXIT=0
    GH_STUB_PENDING_FINAL_EXIT=0
    GH_STUB_PENDING_STDERR=""
    GH_STUB_THREADS_OUTPUT='{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}'
    GH_STUB_THREADS_FINAL_OUTPUT=""
    GH_STUB_THREADS_FINAL_FROM_CALL=2
    GH_STUB_THREADS_EXIT=0
    GH_STUB_GET_REVIEW_OUTPUT=""
    GH_STUB_GET_REVIEW_STDERR=""
    GH_STUB_GET_REVIEW_EXIT=0
    GH_STUB_EVENTS_OUTPUT=""
    GH_STUB_EVENTS_STDERR=""
    GH_STUB_EVENTS_EXIT=0
    local kind
    for kind in CREATE UPDATE_REVIEW UPDATE_COMMENT ADD_THREAD DELETE_COMMENT DELETE_REVIEW; do
        printf -v "GH_STUB_${kind}_OUTPUT" '%s' ""
        printf -v "GH_STUB_${kind}_STDERR" '%s' ""
        printf -v "GH_STUB_${kind}_EXIT" '%s' 0
    done

    gh() {
        printf '%s\n' "$*" >> "${GH_ARGS_FILE}"
        printf '%s\n' "---" >> "${GH_ARGV_FILE}"
        printf '%s\n' "$@" >> "${GH_ARGV_FILE}"
        if [[ "$*" == *"--input"* ]]; then
            cat > "${GH_STDIN_FILE}"
        fi

        if [[ "$*" == *"reviews(states: [PENDING]"* ]]; then
            local count out exit_code
            count=$(cat "${PENDING_COUNT_FILE}")
            count=$((count + 1))
            printf '%s\n' "${count}" > "${PENDING_COUNT_FILE}"
            out="${GH_STUB_PENDING_EMPTY}"
            if [[ -n "${GH_STUB_PENDING_OUTPUT}" && ${count} -ge ${GH_STUB_PENDING_FROM_CALL} ]]; then
                out="${GH_STUB_PENDING_OUTPUT}"
            fi
            if [[ -n "${GH_STUB_PENDING_FINAL_OUTPUT}" && ${count} -ge ${GH_STUB_PENDING_FINAL_FROM_CALL} ]]; then
                out="${GH_STUB_PENDING_FINAL_OUTPUT}"
            fi
            exit_code="${GH_STUB_PENDING_EXIT}"
            if [[ -n "${GH_STUB_PENDING_FINAL_OUTPUT}" && ${count} -ge ${GH_STUB_PENDING_FINAL_FROM_CALL} ]]; then
                exit_code="${GH_STUB_PENDING_FINAL_EXIT}"
            fi
            [[ -z "${GH_STUB_PENDING_STDERR}" ]] || printf '%s\n' "${GH_STUB_PENDING_STDERR}" >&2
            [[ -z "${out}" ]] || printf '%s\n' "${out}"
            return "${exit_code}"
        fi

        if [[ "$*" == *"reviewThreads(first: 100"* ]]; then
            local count out
            count=$(cat "${THREADS_COUNT_FILE}")
            count=$((count + 1))
            printf '%s\n' "${count}" > "${THREADS_COUNT_FILE}"
            out="${GH_STUB_THREADS_OUTPUT}"
            if [[ -n "${GH_STUB_THREADS_FINAL_OUTPUT}" && ${count} -ge ${GH_STUB_THREADS_FINAL_FROM_CALL} ]]; then
                out="${GH_STUB_THREADS_FINAL_OUTPUT}"
            fi
            [[ -z "${out}" ]] || printf '%s\n' "${out}"
            return "${GH_STUB_THREADS_EXIT}"
        fi

        # shellcheck disable=SC2016  # literal GraphQL text ($threadId), not a shell variable
        if [[ "$*" == *'node(id: $threadId)'* ]]; then
            printf '%s\n' '{"data":{"node":{"comments":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}'
            return 0
        fi

        if [[ "$*" == *"/events"* ]]; then
            [[ -z "${GH_STUB_EVENTS_STDERR}" ]] || printf '%s\n' "${GH_STUB_EVENTS_STDERR}" >&2
            [[ -z "${GH_STUB_EVENTS_OUTPUT}" ]] || printf '%s\n' "${GH_STUB_EVENTS_OUTPUT}"
            return "${GH_STUB_EVENTS_EXIT}"
        fi

        if [[ "$*" =~ ^api\ repos/shopware/shopware/pulls/[0-9]+/reviews/[0-9]+$ ]]; then
            [[ -z "${GH_STUB_GET_REVIEW_STDERR}" ]] || printf '%s\n' "${GH_STUB_GET_REVIEW_STDERR}" >&2
            [[ -z "${GH_STUB_GET_REVIEW_OUTPUT}" ]] || printf '%s\n' "${GH_STUB_GET_REVIEW_OUTPUT}"
            return "${GH_STUB_GET_REVIEW_EXIT}"
        fi

        if [[ "$*" == *"head.sha"* ]]; then
            [[ -z "${GH_STUB_HEAD_STDERR}" ]] || printf '%s\n' "${GH_STUB_HEAD_STDERR}" >&2
            if [[ -n "${GH_STUB_HEAD_OUTPUT}" ]]; then
                printf '%s\n' "${GH_STUB_HEAD_OUTPUT}"
            else
                printf '%s\n' "${GH_STUB_HEAD_SHA}"
            fi
            return "${GH_STUB_HEAD_EXIT}"
        fi

        if [[ "$*" == *"/files?per_page=100&page="* ]]; then
            [[ -z "${GH_STUB_FILES_STDERR}" ]] || printf '%s\n' "${GH_STUB_FILES_STDERR}" >&2
            printf '%s\n' "${GH_STUB_FILES_OUTPUT}"
            return "${GH_STUB_FILES_EXIT}"
        fi

        local kind=""
        if [[ "$*" == *"addPullRequestReviewThread("* ]]; then
            kind=ADD_THREAD
        elif [[ "$*" == *"addPullRequestReview("* ]]; then
            kind=CREATE
        elif [[ "$*" == *"updatePullRequestReviewComment("* ]]; then
            kind=UPDATE_COMMENT
        elif [[ "$*" == *"updatePullRequestReview("* ]]; then
            kind=UPDATE_REVIEW
        elif [[ "$*" == *"deletePullRequestReviewComment("* ]]; then
            kind=DELETE_COMMENT
        elif [[ "$*" == *"deletePullRequestReview("* ]]; then
            kind=DELETE_REVIEW
        fi
        if [[ -n "${kind}" ]]; then
            local out_var="GH_STUB_${kind}_OUTPUT" err_var="GH_STUB_${kind}_STDERR" exit_var="GH_STUB_${kind}_EXIT"
            [[ -z "${!err_var:-}" ]] || printf '%s\n' "${!err_var}" >&2
            [[ -z "${!out_var:-}" ]] || printf '%s\n' "${!out_var}"
            return "${!exit_var:-0}"
        fi

        printf 'unexpected gh call: %s\n' "$*" >&2
        return 1
    }
}

empty_pending_response() {
    printf '%s\n' "${GH_STUB_PENDING_EMPTY}"
}


create_success_output() {
    printf '%s\n' '{"data":{"addPullRequestReview":{"pullRequestReview":{"id":"PRR_pending","fullDatabaseId":"6462632635","state":"PENDING"}}}}'
}

update_review_success_output() {
    printf '%s\n' '{"data":{"updatePullRequestReview":{"pullRequestReview":{"id":"PRR_pending"}}}}'
}

update_comment_success_output() {
    printf '%s\n' '{"data":{"updatePullRequestReviewComment":{"pullRequestReviewComment":{"id":"PRRC_101"}}}}'
}

add_thread_success_output() {
    printf '%s\n' '{"data":{"addPullRequestReviewThread":{"thread":{"id":"PRRT_new"}}}}'
}

delete_comment_success_output() {
    printf '%s\n' '{"data":{"deletePullRequestReviewComment":{"pullRequestReviewComment":{"id":"PRRC_102"}}}}'
}

delete_review_success_output() {
    printf '%s\n' '{"data":{"deletePullRequestReview":{"pullRequestReview":{"id":"PRR_pending","state":"PENDING"}}}}'
}

assert_no_mutations() {
    ! grep -qE 'addPullRequestReview\(|addPullRequestReviewThread\(|updatePullRequestReview\(|updatePullRequestReviewComment\(|deletePullRequestReviewComment\(|deletePullRequestReview\(' "${GH_ARGS_FILE}" \
        || fail "Expected no mutations, got: $(cat "${GH_ARGS_FILE}")"
}

assert_mutation_count() {
    local pattern="$1" expected="$2" actual
    actual=$(grep -cF -- "${pattern}" "${GH_ARGS_FILE}" || true)
    [[ "${actual}" -eq "${expected}" ]] \
        || fail "Expected ${expected} call(s) matching '${pattern}', got ${actual}: $(cat "${GH_ARGS_FILE}")"
}

assert_arg() {
    grep -qxF -- "$1" "${GH_ARGV_FILE}" \
        || fail "Expected argument '${1}', got: $(cat "${GH_ARGV_FILE}")"
}

assert_stdin_jq() {
    jq -e "$1" "${GH_STDIN_FILE}" >/dev/null \
        || fail "stdin JSON check failed: $1; got: $(cat "${GH_STDIN_FILE}")"
}

# ============================================================================
# pr_review_draft — creation
# ============================================================================

@test "pr_review_draft creates a draft with body and new threads in one mutation and returns the re-read draft" {
    # Fails when creation splits calls, omits the body, or skips the final re-read.
    local comment1 comment2 thread1 thread2
    comment1=$(pending_comment_json "PRRC_new1" "5019260782" 8 "new single")
    comment2=$(pending_comment_json "PRRC_new2" "5019271801" 8 "new range")
    thread1=$(pending_thread_json "PRRT_new1" "[${comment1}]")
    thread2=$(pending_thread_json "PRRT_new2" "[${comment2}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_PENDING_FROM_CALL=2
    GH_STUB_CREATE_OUTPUT=$(create_success_output)
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread1},${thread2}]" false "TEND")

    run tool_pr_review_draft '{
        "number": 1,
        "body": "draft body",
        "comments": [
            {"path": "notes.txt", "line": 8, "body": "new single"},
            {"path": "notes.txt", "line": 8, "start_line": 6, "start_side": "RIGHT", "body": "new range"}
        ]
    }'
    assert_success

    assert_mutation_count "addPullRequestReview(input:" 1
    assert_mutation_count "addPullRequestReviewThread(" 0
    assert_arg "body=draft body"
    assert_arg "pullRequestId=PR_1"
    assert_arg "commitOID=0123456789abcdef0123456789abcdef01234567"
    grep -qF 'threads: [{path: "notes.txt", line: 8, side: RIGHT, body: "new single"}' "${GH_ARGS_FILE}" \
        || fail "Expected first thread in the create mutation: $(cat "${GH_ARGS_FILE}")"
    grep -qF 'startLine: 6, startSide: RIGHT' "${GH_ARGS_FILE}" \
        || fail "Expected multi-line start fields in the create mutation: $(cat "${GH_ARGS_FILE}")"

    run jq -e '
        .review_id == "6462632635"
        and .id == "PRR_pending"
        and .state == "PENDING"
        and .body == "draft body"
        and (.comments | length) == 2
        and .comments[0].comment_id == "5019260782"
        and .comments[0].body == "new single"
    ' <<< "${output}"
    assert_success
}

@test "pr_review_draft errors when there is no pending review and nothing to create" {
    # Fails when an empty draft request creates a bodyless review.
    run tool_pr_review_draft '{"number": 1}'
    assert_failure
    assert_output --partial "no pending review and nothing to create"
    assert_no_mutations
}

@test "pr_review_draft errors when creating a draft with comments and no body" {
    # Fails when a new draft is created without the required body.
    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "creating a draft requires a non-empty body"
    assert_no_mutations
}

@test "pr_review_draft rejects an update comment_id when there is no pending review" {
    # Fails when a create ignores an update comment_id and creates a draft anyway.
    run tool_pr_review_draft '{
        "number": 1,
        "body": "draft body",
        "comments": [{"comment_id": "5019260782", "body": "new"}]
    }'
    assert_failure
    assert_output --partial "comment_id 5019260782 is not in the pending review draft"
    assert_no_mutations
}

@test "pr_review_draft rejects an invalid new anchor when creating a draft before any mutation" {
    # Fails when draft creation skips anchor validation and sends a bad thread.
    run tool_pr_review_draft '{
        "number": 1,
        "body": "draft body",
        "comments": [{"path": "notes.txt", "line": 99, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "line not on the declared side"
    assert_no_mutations
}

@test "pr_review_draft rejects an unknown new anchor when creating a draft before any mutation" {
    # Fails when a missing patch on the create path is treated as valid.
    GH_STUB_FILES_OUTPUT='[{"filename":"notes.txt"}]'
    run tool_pr_review_draft '{
        "number": 1,
        "body": "draft body",
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "missing patch"
    assert_no_mutations
}

@test "pr_review_draft rejects a new anchor when the PR head moved after the pending preflight" {
    # Fails when creation validates anchors against a head fetched separately from headRefOid used for commitOID.
    GH_STUB_HEAD_OUTPUT="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    run tool_pr_review_draft '{
        "number": 1,
        "body": "draft body",
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "commit_id does not match the PR head"
    assert_no_mutations
}

@test "pr_review_draft fails when the create mutation returns no review payload" {
    # Fails when a null create payload is treated as success.
    GH_STUB_CREATE_OUTPUT='{"data":{"addPullRequestReview":{"pullRequestReview":null}}}'
    run tool_pr_review_draft '{"number": 1, "body": "draft body"}'
    assert_failure
    assert_output --partial "draft creation failed"
    assert_output --partial "no pending review payload"
}

# ============================================================================
# pr_review_draft — existing draft state table
# ============================================================================

@test "pr_review_draft no-op returns the current draft with no mutations" {
    # Fails when an unchanged body or comment sends a mutation or a re-read.
    local comment thread
    comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "same body")
    thread=$(pending_thread_json "PRRT_1" "[${comment}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "same body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread}]" false "TEND")

    run tool_pr_review_draft '{
        "number": 1,
        "body": "same body",
        "comments": [{"comment_id": "5019260782", "body": "same body"}]
    }'
    assert_success
    assert_no_mutations
    [[ $(cat "${PENDING_COUNT_FILE}") -eq 1 ]] || fail "Expected no final re-read for a no-op"
    run jq -e '.review_id == "6462632635" and .body == "same body" and (.comments | length) == 1' <<< "${output}"
    assert_success
}

@test "pr_review_draft updates the draft body and returns the re-read draft" {
    # Fails when the body update is skipped or the old draft is returned.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FINAL_OUTPUT=$(pending_review_response "6462632635" "new body")
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)

    run tool_pr_review_draft '{"number": 1, "body": "new body"}'
    assert_success
    assert_mutation_count "updatePullRequestReview(input:" 1
    assert_arg "reviewId=PRR_pending"
    assert_arg "body=new body"
    [[ $(cat "${PENDING_COUNT_FILE}") -eq 2 ]] || fail "Expected a final re-read after the mutation"
    run jq -e '.body == "new body"' <<< "${output}"
    assert_success
}

@test "pr_review_draft updates an existing draft comment body" {
    # Fails when an update item is sent as a new thread or not sent at all.
    local comment thread
    comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "old comment")
    thread=$(pending_thread_json "PRRT_1" "[${comment}]")
    local updated_comment updated_thread
    updated_comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "new comment")
    updated_thread=$(pending_thread_json "PRRT_1" "[${updated_comment}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread}]" false "TEND")
    GH_STUB_THREADS_FINAL_OUTPUT=$(threads_page "[${updated_thread}]" false "TEND")
    GH_STUB_UPDATE_COMMENT_OUTPUT=$(update_comment_success_output)

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"comment_id": "5019260782", "body": "new comment"}]
    }'
    assert_success
    assert_mutation_count "updatePullRequestReviewComment(input:" 1
    assert_arg "id=PRRC_101"
    assert_arg "body=new comment"
    run jq -e '.comments[0].body == "new comment"' <<< "${output}"
    assert_success
}

@test "pr_review_draft adds new single-line and multi-line threads to an existing draft" {
    # Fails when new threads are not added through addPullRequestReviewThread or lose start fields.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_ADD_THREAD_OUTPUT=$(add_thread_success_output)

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [
            {"path": "notes.txt", "line": 8, "body": "new single"},
            {"path": "notes.txt", "line": 8, "start_line": 6, "start_side": "RIGHT", "body": "new range"}
        ]
    }'
    assert_success
    assert_mutation_count "addPullRequestReviewThread(input:" 2
    assert_arg "reviewId=PRR_pending"
    assert_arg "path=notes.txt"
    assert_arg "line=8"
    assert_arg "side=RIGHT"
    assert_arg "body=new single"
    assert_arg "startLine=6"
    assert_arg "startSide=RIGHT"
    assert_arg "body=new range"
}

@test "pr_review_draft keeps unnamed comments when delete_missing is false" {
    # Fails when delete_missing defaults to true.
    local c101 c102 t1 t2
    c101=$(pending_comment_json "PRRC_101" "5019260782" 8 "keep")
    c102=$(pending_comment_json "PRRC_102" "5019260783" 8 "unnamed")
    t1=$(pending_thread_json "PRRT_1" "[${c101}]")
    t2=$(pending_thread_json "PRRT_2" "[${c102}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${t1},${t2}]" false "TEND")

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"comment_id": "5019260782", "body": "keep"}]
    }'
    assert_success
    assert_no_mutations
}

@test "pr_review_draft deletes unnamed comments when delete_missing is true" {
    # Fails when delete_missing leaves an existing draft comment in place.
    local c101 c102 t1 t2
    c101=$(pending_comment_json "PRRC_101" "5019260782" 8 "keep")
    c102=$(pending_comment_json "PRRC_102" "5019260783" 8 "delete me")
    t1=$(pending_thread_json "PRRT_1" "[${c101}]")
    t2=$(pending_thread_json "PRRT_2" "[${c102}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${t1},${t2}]" false "TEND")
    GH_STUB_DELETE_COMMENT_OUTPUT=$(delete_comment_success_output)

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"comment_id": "5019260782", "body": "keep"}],
        "delete_missing": true
    }'
    assert_success
    assert_mutation_count "deletePullRequestReviewComment(input:" 1
    assert_arg "id=PRRC_102"
    assert_mutation_count "updatePullRequestReviewComment(input:" 0
}

@test "pr_review_draft allows clearing the draft body" {
    # Fails when an explicit empty body is treated as omitted or refused.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FINAL_OUTPUT=$(pending_review_response "6462632635" "")
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)

    run tool_pr_review_draft '{"number": 1, "body": ""}'
    assert_success
    assert_mutation_count "updatePullRequestReview(input:" 1
    assert_arg "body="
    run jq -e '.body == ""' <<< "${output}"
    assert_success
}

@test "pr_review_draft sends a body update for a bodyless draft and reports GitHub's failure" {
    # Fails when the bodyless draft update is pre-empted or the error omits the draft id.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "")
    GH_STUB_UPDATE_REVIEW_EXIT=1
    GH_STUB_UPDATE_REVIEW_STDERR="gh: Could not edit a review with a missing body. (HTTP 422)"

    run tool_pr_review_draft '{"number": 1, "body": "new body"}'
    assert_failure
    assert_output --partial "body update failed for draft 6462632635"
    assert_output --partial "Could not edit a review with a missing body."
    assert_output --partial "without rollback"
    assert_mutation_count "updatePullRequestReview(input:" 1
}

@test "pr_review_draft hides gh's error text on a mutation failure with suppress_errors" {
    # Fails when a failed draft mutation prints gh's error despite suppress_errors.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_UPDATE_REVIEW_EXIT=1
    GH_STUB_UPDATE_REVIEW_STDERR="gh: boom (HTTP 500)"
    run tool_pr_review_draft '{"number": 1, "body": "new body", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_draft hides gh's error text on a creation failure with suppress_errors" {
    # Fails when a failed draft creation prints gh's error despite suppress_errors.
    GH_STUB_CREATE_EXIT=1
    GH_STUB_CREATE_STDERR="gh: boom (HTTP 422)"
    run tool_pr_review_draft '{"number": 1, "body": "draft body", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_draft returns fallback when a draft mutation command fails" {
    # Fails when a failed mutation ignores fallback and returns an error result.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_UPDATE_REVIEW_EXIT=1
    GH_STUB_UPDATE_REVIEW_STDERR="gh: boom (HTTP 500)"
    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "could not update draft"}'
    assert_success
    assert_output "could not update draft"
}

@test "pr_review_draft returns fallback and honors suppress_errors when the create anchor fetch fails" {
    # Fails when a failed create anchor fetch reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_HEAD_EXIT=1
    GH_STUB_HEAD_STDERR="gh: Not Found (HTTP 404)"

    run tool_pr_review_draft '{"number": 1, "body": "draft body", "comments": [{"path": "notes.txt", "line": 8, "body": "new"}], "fallback": "draft unavailable"}'
    assert_success
    assert_output "draft unavailable"

    run tool_pr_review_draft '{"number": 1, "body": "draft body", "comments": [{"path": "notes.txt", "line": 8, "body": "new"}], "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_draft returns fallback and honors suppress_errors when the update anchor fetch fails" {
    # Fails when a failed update anchor fetch reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_HEAD_EXIT=1
    GH_STUB_HEAD_STDERR="gh: Not Found (HTTP 404)"

    run tool_pr_review_draft '{"number": 1, "comments": [{"path": "notes.txt", "line": 8, "body": "new"}], "fallback": "draft unavailable"}'
    assert_success
    assert_output "draft unavailable"

    run tool_pr_review_draft '{"number": 1, "comments": [{"path": "notes.txt", "line": 8, "body": "new"}], "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_draft with a matching review_id updates that draft" {
    # Fails when the wrong draft is updated or the new body is not sent.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FINAL_OUTPUT=$(pending_review_response "6462632635" "new body")
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)

    run tool_pr_review_draft '{"number": 1, "review_id": "6462632635", "body": "new body"}'
    assert_success
    assert_mutation_count "updatePullRequestReview(input:" 1
    assert_arg "reviewId=PRR_pending"
    assert_arg "body=new body"
}

# ============================================================================
# pr_review_draft — preflight failures
# ============================================================================

@test "pr_review_draft rejects duplicate comment ids before any mutation" {
    # Fails when the same draft comment is updated twice in one call.
    local comment thread
    comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "old")
    thread=$(pending_thread_json "PRRT_1" "[${comment}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread}]" false "TEND")

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [
            {"comment_id": "5019260782", "body": "one"},
            {"comment_id": "5019260782", "body": "two"}
        ]
    }'
    assert_failure
    assert_output --partial "comment_id 5019260782 appears more than once"
    assert_no_mutations
}

@test "pr_review_draft rejects an unknown or foreign comment id before any mutation" {
    # Fails when an update item targets a comment outside the pending draft.
    local comment thread
    comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "old")
    thread=$(pending_thread_json "PRRT_1" "[${comment}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread}]" false "TEND")

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"comment_id": "9999999999", "body": "new"}]
    }'
    assert_failure
    assert_output --partial "comment_id 9999999999 is not in the pending review draft"
    assert_no_mutations
}

@test "pr_review_draft rejects anchor fields on an update item before any read or mutation" {
    # Fails when an update item can carry anchor fields such as side or start_line.
    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"comment_id": "5019260782", "side": "LEFT", "body": "new"}]
    }'
    assert_failure
    assert_output --partial "comment_id 5019260782 must not set anchor fields"
    [[ ! -s "${GH_ARGS_FILE}" ]] || fail "Expected no gh call, got: $(cat "${GH_ARGS_FILE}")"
}


@test "pr_review_draft rejects an invalid new anchor before any mutation" {
    # Fails when a line absent from the patch is sent as a new thread.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 99, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "line not on the declared side"
    assert_no_mutations
}

@test "pr_review_draft rejects an unknown new anchor before any mutation" {
    # Fails when a missing patch is treated as valid.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_FILES_OUTPUT='[{"filename":"notes.txt"}]'

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "missing patch"
    assert_no_mutations
}

@test "pr_review_draft rejects a new anchor when the pending review is on another commit" {
    # Fails when update validation validates anchors against the current PR head instead of the pending review commit.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "commit_id does not match the PR head"
    assert_no_mutations
}

@test "pr_review_draft refuses new anchors when the pending review has no commit id" {
    # Fails when a missing draft commit falls back to validating anchors against the current PR head.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body" \
        | jq -c 'del(.data.repository.pullRequest.reviews.nodes[0].commit)')
    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 8, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "the pending review commit is unknown"
    assert_no_mutations
}

@test "pr_review_draft returns fallback and honors suppress_errors when the pending review lookup command fails" {
    # Fails when a failed pending-review lookup reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_PENDING_EXIT=1
    GH_STUB_PENDING_STDERR="gh: Server Error (HTTP 500)"

    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "draft unavailable"}'
    assert_success
    assert_output "draft unavailable"

    run tool_pr_review_draft '{"number": 1, "body": "new body", "suppress_errors": true}'
    assert_failure
    assert_output ""
    assert_no_mutations
}


@test "pr_review_draft rejects a review_id that does not match the pending review" {
    # Fails when a review_id other than the viewer's pending review is mutated.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "7777777777" "mine")

    run tool_pr_review_draft '{"number": 1, "review_id": "6462632635", "body": "new body"}'
    assert_failure
    assert_output --partial "review 6462632635 is not the pending review of pull request 1"
    assert_no_mutations
}

@test "pr_review_draft rejects a supplied review_id when no pending review exists" {
    # Fails when a supplied review_id is ignored and a new draft is created.
    run tool_pr_review_draft '{"number": 1, "review_id": "6462632635", "body": "new body"}'
    assert_failure
    assert_output --partial "review 6462632635 is not the pending review of pull request 1"
    assert_no_mutations
}

# ============================================================================
# pr_review_draft — mid-way failures
# ============================================================================

@test "pr_review_draft stops after a failed mutation and names the operation and draft id" {
    # Fails when a failure mid-way continues to later mutations or hides the draft id.
    local comment thread
    comment=$(pending_comment_json "PRRC_101" "5019260782" 8 "old comment")
    thread=$(pending_thread_json "PRRT_1" "[${comment}]")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_THREADS_OUTPUT=$(threads_page "[${thread}]" false "TEND")
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)
    GH_STUB_UPDATE_COMMENT_EXIT=1
    GH_STUB_UPDATE_COMMENT_STDERR="gh: boom (HTTP 500)"

    run tool_pr_review_draft '{
        "number": 1,
        "body": "new body",
        "comments": [
            {"comment_id": "5019260782", "body": "new comment"},
            {"path": "notes.txt", "line": 8, "body": "new thread"}
        ]
    }'
    assert_failure
    assert_output --partial "comment update 5019260782 failed for draft 6462632635"
    assert_output --partial "without rollback"
    assert_mutation_count "updatePullRequestReview(input:" 1
    assert_mutation_count "updatePullRequestReviewComment(input:" 1
    assert_mutation_count "addPullRequestReviewThread(input:" 0
    [[ $(cat "${PENDING_COUNT_FILE}") -eq 1 ]] || fail "Expected no final re-read after a failed mutation"
}

@test "pr_review_draft reports applied-but-unverified when the final re-read fails" {
    # Fails when a failed re-read after writes is reported as success or without the draft id.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FINAL_OUTPUT='not-json'
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)

    run tool_pr_review_draft '{"number": 1, "body": "new body"}'
    assert_failure
    assert_output --partial "writes were applied to draft 6462632635 but verification failed"
}

@test "pr_review_draft fails when a create or update re-read returns no draft or another draft" {
    # Fails when a re-read returning no draft or another draft is returned as the written draft.
    GH_STUB_CREATE_OUTPUT=$(create_success_output)

    run tool_pr_review_draft '{"number": 1, "body": "draft body"}'
    assert_failure
    assert_output --partial "writes were applied to draft 6462632635 but verification failed: no pending review found"

    printf '0\n' > "${PENDING_COUNT_FILE}"
    printf '0\n' > "${THREADS_COUNT_FILE}"
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "7777777777" "draft body")
    GH_STUB_PENDING_FROM_CALL=2
    run tool_pr_review_draft '{"number": 1, "body": "draft body"}'
    assert_failure
    assert_output --partial "writes were applied to draft 6462632635 but verification failed: re-read returned draft 7777777777"

    printf '0\n' > "${PENDING_COUNT_FILE}"
    printf '0\n' > "${THREADS_COUNT_FILE}"
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FROM_CALL=1
    GH_STUB_PENDING_FINAL_OUTPUT="${GH_STUB_PENDING_EMPTY}"
    GH_STUB_PENDING_FINAL_FROM_CALL=2
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)
    run tool_pr_review_draft '{"number": 1, "body": "new body"}'
    assert_failure
    assert_output --partial "writes were applied to draft 6462632635 but verification failed: no pending review found"

    printf '0\n' > "${PENDING_COUNT_FILE}"
    printf '0\n' > "${THREADS_COUNT_FILE}"
    GH_STUB_PENDING_FINAL_OUTPUT=$(pending_review_response "7777777777" "new body")
    run tool_pr_review_draft '{"number": 1, "body": "new body"}'
    assert_failure
    assert_output --partial "writes were applied to draft 6462632635 but verification failed: re-read returned draft 7777777777"
}

@test "pr_review_draft treats a null thread payload as a failure" {
    # Fails when addPullRequestReviewThread returning thread:null is treated as success.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_ADD_THREAD_OUTPUT='{"data":{"addPullRequestReviewThread":{"thread":null}}}'

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 8, "body": "new thread"}]
    }'
    assert_failure
    assert_output --partial "thread creation notes.txt:8 failed for draft 6462632635"
    assert_output --partial "no valid payload"
    [[ $(cat "${PENDING_COUNT_FILE}") -eq 1 ]] || fail "Expected no final re-read after a null thread payload"
}

# ============================================================================
# pr_review_delete
# ============================================================================

@test "pr_review_delete deletes the pending review through GraphQL" {
    # Fails when the delete mutation uses the wrong id or the response is not returned.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_OUTPUT=$(delete_review_success_output)

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_success
    assert_mutation_count "deletePullRequestReview(input:" 1
    assert_arg "id=PRR_pending"
    run jq -e '.data.deletePullRequestReview.pullRequestReview.id == "PRR_pending"' <<< "${output}"
    assert_success
}

@test "pr_review_delete refuses a non-pending review before any mutation" {
    # Fails when a submitted review reaches the delete mutation.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted"}'

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_failure
    assert_output --partial "is not PENDING"
    assert_no_mutations
}

@test "pr_review_delete surfaces a submitted-review 422 from the mutation" {
    # Fails when GitHub's refusal is swallowed or rewritten.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_EXIT=1
    GH_STUB_DELETE_REVIEW_STDERR="gh: Can not delete a non-pending pull request review (HTTP 422)"
    GH_STUB_DELETE_REVIEW_OUTPUT='{"message":"Can not delete a non-pending pull request review"}'

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_failure
    assert_output --partial "Can not delete a non-pending pull request review"
    assert_output --partial "HTTP 422"
}

@test "pr_review_delete fails on a null deleted review payload" {
    # Fails when deletePullRequestReview returning pullRequestReview:null is treated as success.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_OUTPUT='{"data":{"deletePullRequestReview":{"pullRequestReview":null}}}'

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_failure
    assert_output --partial "no deleted review payload"
}

@test "pr_review_delete fails on a deleted review payload with another node id" {
    # Fails when the deleted review payload does not match the requested review.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_OUTPUT='{"data":{"deletePullRequestReview":{"pullRequestReview":{"id":"PRR_other","state":"PENDING"}}}}'

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_failure
    assert_output --partial "GitHub returned review PRR_other, expected PRR_pending"
}

@test "pr_review_delete fails when the PR-scoped review read fails" {
    # Fails when a missing review or wrong PR reaches the delete mutation, a fallback is ignored, or suppress_errors leaks error text.
    GH_STUB_GET_REVIEW_EXIT=1
    GH_STUB_GET_REVIEW_STDERR="gh: Not Found (HTTP 404)"

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635"}'
    assert_failure
    assert_output --partial "reading review 6462632635 on pull request 1 failed"
    assert_no_mutations

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635", "fallback": "delete unavailable"}'
    assert_success
    assert_output "delete unavailable"

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_delete returns fallback and honors suppress_errors when the delete mutation fails" {
    # Fails when a failed delete gh command reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_EXIT=1
    GH_STUB_DELETE_REVIEW_STDERR="gh: boom (HTTP 500)"

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635", "fallback": "delete unavailable"}'
    assert_success
    assert_output "delete unavailable"

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

# ============================================================================
# pr_review_submit — pending review extension
# ============================================================================

@test "pr_review_submit rejects review_id combined with comments" {
    # Fails when review_id and comments reach a write path.
    run tool_pr_review_submit '{
        "number": 1,
        "review_id": "6462632635",
        "comments": [{"path": "notes.txt", "line": 8, "body": "n"}]
    }'
    assert_failure
    assert_output --partial "review_id cannot be combined with comments"
    [[ ! -s "${GH_ARGS_FILE}" ]] || fail "Expected no gh call, got: $(cat "${GH_ARGS_FILE}")"
}

@test "pr_review_submit with review_id submits the pending review through REST events with a body override" {
    # Fails when the pending path uses a different endpoint, omits the event, or drops the body override.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft body"}'
    GH_STUB_EVENTS_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"COMMENTED","body":"override body"}'

    run tool_pr_review_submit '{
        "number": 1,
        "review_id": "6462632635",
        "event": "comment",
        "body": "override body"
    }'
    assert_success
    grep -qF "api repos/shopware/shopware/pulls/1/reviews/6462632635/events -X POST --input -" "${GH_ARGS_FILE}" \
        || fail "Expected the REST events endpoint: $(cat "${GH_ARGS_FILE}")"
    assert_stdin_jq '.event == "COMMENT" and .body == "override body"'
    assert_output --partial '"state":"COMMENTED"'
}

@test "pr_review_submit with review_id request_changes uses the draft body when body is omitted" {
    # Fails when request_changes ignores a non-empty draft body.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft body"}'
    GH_STUB_EVENTS_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"CHANGES_REQUESTED","body":"draft body"}'

    run tool_pr_review_submit '{
        "number": 1,
        "review_id": "6462632635",
        "event": "request_changes"
    }'
    assert_success
    assert_stdin_jq '.event == "REQUEST_CHANGES" and .body == "draft body"'
}

@test "pr_review_submit with review_id request_changes fails when both bodies are empty" {
    # Fails when request_changes with an empty effective body reaches the POST.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":""}'

    run tool_pr_review_submit '{
        "number": 1,
        "review_id": "6462632635",
        "event": "request_changes"
    }'
    assert_failure
    assert_output --partial "body is required when event is request_changes"
    ! grep -qF "/events" "${GH_ARGS_FILE}" || fail "Expected no POST events call"
}

@test "pr_review_submit with review_id refuses a non-pending review before POST" {
    # Fails when a submitted review reaches the events POST.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_submitted","state":"COMMENTED","body":"submitted"}'

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "approve"}'
    assert_failure
    assert_output --partial "is not PENDING"
    ! grep -qF "/events" "${GH_ARGS_FILE}" || fail "Expected no POST events call"
}

@test "pr_review_submit with review_id fails when the response state does not match the event" {
    # Fails when a submit response with the wrong state is treated as success.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft body"}'
    GH_STUB_EVENTS_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"COMMENTED","body":"draft body"}'

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "approve"}'
    assert_failure
    assert_output --partial "returned state COMMENTED"
    assert_output --partial "expected APPROVED"
}

@test "pr_review_submit with review_id approve posts the APPROVE event" {
    # Fails when approve maps to another event or adds an empty body.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft body"}'
    GH_STUB_EVENTS_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"APPROVED","body":"draft body"}'

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "approve"}'
    assert_success
    assert_stdin_jq '.event == "APPROVE" and (has("body") | not)'
}

@test "pr_review_submit with review_id returns fallback and honors suppress_errors when the review read fails" {
    # Fails when a failed review read reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_GET_REVIEW_EXIT=1
    GH_STUB_GET_REVIEW_STDERR="gh: Not Found (HTTP 404)"

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "comment", "fallback": "submit unavailable"}'
    assert_success
    assert_output "submit unavailable"

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "comment", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_submit with review_id returns fallback and honors suppress_errors when the events POST fails" {
    # Fails when a failed events POST reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft body"}'
    GH_STUB_EVENTS_EXIT=1
    GH_STUB_EVENTS_STDERR="gh: boom (HTTP 500)"

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "comment", "fallback": "submit unavailable"}'
    assert_success
    assert_output "submit unavailable"

    run tool_pr_review_submit '{"number": 1, "review_id": "6462632635", "event": "comment", "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_draft ignores fallback when a draft mutation returns GraphQL errors" {
    # Fails when a GraphQL errors payload returns fallback text as success.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_UPDATE_REVIEW_OUTPUT='{"errors":[{"message":"Could not update the review"}]}'

    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "body update failed for draft 6462632635"
    refute_output --partial "fb-text"
}

@test "pr_review_draft returns fallback text when the draft creation command fails" {
    # Fails when a failed gh command for creation reports an error instead of the caller's fallback text.
    GH_STUB_CREATE_EXIT=1
    GH_STUB_CREATE_STDERR="gh: boom (HTTP 500)"

    run tool_pr_review_draft '{"number": 1, "body": "draft body", "fallback": "could not create draft"}'
    assert_success
    assert_output "could not create draft"
}

@test "pr_review_delete ignores fallback when the delete mutation returns GraphQL errors" {
    # Fails when a GraphQL errors payload returns fallback text as success.
    GH_STUB_GET_REVIEW_OUTPUT='{"id":6462632635,"node_id":"PRR_pending","state":"PENDING","body":"draft"}'
    GH_STUB_DELETE_REVIEW_OUTPUT='{"errors":[{"message":"Could not delete the review"}]}'

    run tool_pr_review_delete '{"number": 1, "review_id": "6462632635", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "deleting review 6462632635 on pull request 1 failed"
    refute_output --partial "fb-text"
}

@test "pr_review_draft ignores fallback when the pending review lookup returns GraphQL errors" {
    # Fails when a GraphQL NOT_FOUND payload on the pending review lookup returns fallback text as success.
    GH_STUB_PENDING_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'

    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "pending review lookup failed"
    refute_output --partial "fb-text"
}


@test "pr_review_draft refuses a line 0 new comment through anchor validation" {
    # Fails when line 0 is rejected as malformed input before anchor validation.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")

    run tool_pr_review_draft '{
        "number": 1,
        "comments": [{"path": "notes.txt", "line": 0, "body": "new"}]
    }'
    assert_failure
    assert_output --partial "anchor validation refused"
    assert_output --partial "line not on the declared side"
    assert_no_mutations
}

@test "pr_review_draft does not answer a malformed files page with fallback" {
    # Fails when a malformed files response applies fallback text as success.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "draft body")
    GH_STUB_FILES_OUTPUT="not json"

    run tool_pr_review_draft '{"number": 1, "comments": [{"path": "notes.txt", "line": 8, "body": "new"}], "fallback": "draft unavailable"}'
    assert_failure
    assert_output --partial "malformed files page 1"
    refute_output --partial "draft unavailable"
    assert_no_mutations
}

@test "pr_review_draft ignores fallback when a draft mutation returns GraphQL errors with a nonzero gh exit" {
    # Fails when a GraphQL error from gh on a nonzero exit returns fallback text as success.
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_UPDATE_REVIEW_OUTPUT='{"errors":[{"message":"Could not update the review"}]}'
    GH_STUB_UPDATE_REVIEW_EXIT=1
    GH_STUB_UPDATE_REVIEW_STDERR="gh: GraphQL: Could not update the review"

    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "body update failed for draft 6462632635"
    assert_output --partial "GraphQL errors"
    refute_output --partial "fb-text"
}

@test "pr_review_draft ignores fallback when the pending review lookup returns GraphQL NOT_FOUND with a nonzero gh exit" {
    # Fails when a GraphQL NOT_FOUND from gh on a nonzero exit returns fallback text as success.
    GH_STUB_PENDING_OUTPUT='{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a node"}]}'
    GH_STUB_PENDING_EXIT=1
    GH_STUB_PENDING_STDERR="gh: GraphQL: Could not resolve to a node"

    run tool_pr_review_draft '{"number": 1, "body": "new body", "fallback": "fb-text"}'
    assert_failure
    assert_output --partial "pending review lookup failed"
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fb-text"
    assert_no_mutations
}

@test "pr_review_draft updates a draft whose pending comments are larger than the argument size limit" {
    # Fails when accumulated pending comments are passed to jq as a command argument: the preflight and update lookup jq never run, the comment update is skipped, and the re-read loses the comments.
    local big small small_updated thread
    big=$(pending_comment_json "PRRC_big" "5019260782" 8 "" | jq -c '.body = "x" * 1200000')
    small=$(pending_comment_json "PRRC_small" "5019260783" 8 "old comment")
    small_updated=$(pending_comment_json "PRRC_small" "5019260783" 8 "updated comment")
    thread=$(pending_thread_json "PRRT_1" "[]" 8 null "")
    GH_STUB_PENDING_OUTPUT=$(pending_review_response "6462632635" "old body")
    GH_STUB_PENDING_FINAL_OUTPUT=$(pending_review_response "6462632635" "updated body")
    GH_STUB_THREADS_OUTPUT=$(jq -cs '
        .[0] + {comments: {nodes: [.[1], .[2]], pageInfo: {hasNextPage: false, endCursor: null}}}
        | {data: {repository: {pullRequest: {reviewThreads: {nodes: [.], pageInfo: {hasNextPage: false, endCursor: "TEND"}}}}}}
    ' <<< "${thread}"$'\n'"${big}"$'\n'"${small}")
    GH_STUB_THREADS_FINAL_OUTPUT=$(jq -cs '
        .[0] + {comments: {nodes: [.[1], .[2]], pageInfo: {hasNextPage: false, endCursor: null}}}
        | {data: {repository: {pullRequest: {reviewThreads: {nodes: [.], pageInfo: {hasNextPage: false, endCursor: "TEND"}}}}}}
    ' <<< "${thread}"$'\n'"${big}"$'\n'"${small_updated}")
    GH_STUB_UPDATE_REVIEW_OUTPUT=$(update_review_success_output)
    GH_STUB_UPDATE_COMMENT_OUTPUT=$(update_comment_success_output)

    # Not through run: output carries the oversized comment body.
    local draft="${BATS_TEST_TMPDIR}/draft.json"
    tool_pr_review_draft '{
        "number": 1,
        "body": "updated body",
        "comments": [{"comment_id": "5019260783", "body": "updated comment"}]
    }' > "${draft}"

    assert_mutation_count "updatePullRequestReview(input:" 1
    assert_mutation_count "updatePullRequestReviewComment(input:" 1
    assert_arg "id=PRRC_small"
    assert_arg "body=updated comment"
    [[ $(cat "${PENDING_COUNT_FILE}") -eq 2 ]] || fail "Expected a final re-read after the mutation"
    run jq -c '[.review_id, .body, (.comments | map(.body | length)), .comments[1].body]' "${draft}"
    assert_output '["6462632635","updated body",[1200000,15],"updated comment"]'
}
