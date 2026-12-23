#!/usr/bin/env bash
# PR review thread write tools and pending-thread reply path for gh-tooling
# Tools: pr_thread_set_resolved, pr_review_reply (pending thread path)

#######################################
# Set the resolved state of a review thread.
# Resolves or unresolves one thread by GraphQL node ID. The response must carry
# a non-null thread with an id and the requested isResolved value; GitHub's own
# refusal, including NOT_FOUND for an unknown thread, is surfaced.
# Arguments:
#   $1 JSON arguments: thread_id (required), resolved (required boolean),
#      suppress_errors, fallback.
# Outputs:
#   The GraphQL mutation response on stdout.
# Returns:
#   0 on success; otherwise 1, or 2 when the gh command failed.
#######################################
tool_pr_thread_set_resolved() {
    local args="$1"

    local thread_id resolved suppress_errors
    thread_id=$(printf '%s' "${args}" | jq -r '.thread_id // empty')
    resolved=$(printf '%s' "${args}" | jq -r '.resolved | tostring')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')

    if [[ -z "${thread_id}" ]]; then
        printf '%s\n' "Error: thread_id is required for pr_thread_set_resolved"
        return 1
    fi

    local mutation_name query
    if [[ "${resolved}" == "true" ]]; then
        mutation_name="resolveReviewThread"
        query="mutation(\$threadId: ID!) { resolveReviewThread(input: {threadId: \$threadId}) { thread { id isResolved } } }"
    else
        mutation_name="unresolveReviewThread"
        query="mutation(\$threadId: ID!) { unresolveReviewThread(input: {threadId: \$threadId}) { thread { id isResolved } } }"
    fi

    log "INFO" "pr_thread_set_resolved: ${mutation_name} ${thread_id}"
    local response exit=0
    _gh_graphql_request response gh api graphql \
        -f "query=${query}" -f "threadId=${thread_id}" || exit=$?
    if [[ ${exit} -ne 0 ]]; then
        if [[ ${exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_thread_set_resolved: ${response}"
            return "${exit}"
        fi
        printf '%s\n' "Error: pr_thread_set_resolved: ${response}"
        return "${exit}"
    fi

    local returned_id returned_state
    if ! returned_id=$(printf '%s' "${response}" | jq -er --arg key "${mutation_name}" \
        '.data[$key].thread.id | strings | select(length > 0)' 2>/dev/null); then
        printf '%s\n' "Error: pr_thread_set_resolved: GitHub returned no thread for ${thread_id}"
        return 1
    fi
    returned_state=$(printf '%s' "${response}" | jq -r --arg key "${mutation_name}" \
        '.data[$key].thread.isResolved' 2>/dev/null)
    if [[ "${returned_state}" != "${resolved}" ]]; then
        printf '%s\n' "Error: pr_thread_set_resolved: thread ${thread_id} reports isResolved=${returned_state}, expected ${resolved}"
        return 1
    fi

    printf '%s\n' "${response}"
}

#######################################
# Reply to a thread inside the viewer's pending review for a pull request.
# Preflight checks that the thread belongs to the pending review of `number`;
# when no pending review exists the fixed error tells the caller to use
# comment_id for submitted threads. Then adds the reply through
# addPullRequestReviewThreadReply with that pending review ID. A missing
# comment payload is a failure, not a silent success.
# Globals:
#   none
# Arguments:
#   $1 repository in owner/repo format,
#   $2 pull request number,
#   $3 review thread node ID,
#   $4 reply body text,
#   $5 the tool arguments JSON, for fallback and suppress_errors.
# Outputs:
#   The GraphQL mutation response on stdout, or an error message.
# Returns:
#   0 on success; otherwise 1, or 2 when a gh command failed.
#######################################
_gh_review_reply_pending_thread() {
    local repo="$1" number="$2" thread_id="$3" body="$4" args="$5"
    local suppress_errors
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')
    local owner="${repo%%/*}" name="${repo##*/}"

    local preflight_query="query(\$owner: String!, \$name: String!, \$number: Int!, \$threadId: ID!) { repository(owner: \$owner, name: \$name) { pullRequest(number: \$number) { id reviews(states: [PENDING], first: 10) { nodes { id } } } } node(id: \$threadId) { ... on PullRequestReviewThread { id pullRequest { id } comments(first: 1) { nodes { state pullRequestReview { id } } } } } }"

    local preflight exit=0
    _gh_graphql_request preflight gh api graphql \
        -f "query=${preflight_query}" \
        -f "owner=${owner}" \
        -f "name=${name}" \
        -F "number=${number}" \
        -f "threadId=${thread_id}" || exit=$?
    if [[ ${exit} -ne 0 ]]; then
        if [[ ${exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_reply: pending-thread preflight failed: ${preflight}"
            return "${exit}"
        fi
        printf '%s\n' "Error: pr_review_reply: pending-thread preflight failed: ${preflight}"
        return "${exit}"
    fi

    local pending_review_id pr_id thread_pr_id comment_review_id
    pr_id=$(printf '%s' "${preflight}" | jq -r '.data.repository.pullRequest.id // empty' 2>/dev/null)
    pending_review_id=$(printf '%s' "${preflight}" | jq -r '.data.repository.pullRequest.reviews.nodes[0].id // empty' 2>/dev/null)
    thread_pr_id=$(printf '%s' "${preflight}" | jq -r '.data.node.pullRequest.id // empty' 2>/dev/null)
    comment_review_id=$(printf '%s' "${preflight}" | jq -r '.data.node.comments.nodes[0].pullRequestReview.id // empty' 2>/dev/null)

    if [[ -z "${pr_id}" ]]; then
        printf '%s\n' "Error: pr_review_reply: pull request ${number} was not found in ${repo}; check the repository and pull request number"
        return 1
    fi
    if [[ -z "${thread_pr_id}" ]]; then
        printf '%s\n' "Error: pr_review_reply: thread_id ${thread_id} was not found or is not a review thread; use comment_id for submitted threads"
        return 1
    fi
    if [[ -z "${pending_review_id}" ]]; then
        printf '%s\n' "Error: pr_review_reply: thread_id requires a pending review thread; use comment_id for submitted threads"
        return 1
    fi
    if [[ "${thread_pr_id}" != "${pr_id}" ]]; then
        printf '%s\n' "Error: pr_review_reply: thread_id ${thread_id} is not a review thread on pull request ${number}; use comment_id for submitted threads"
        return 1
    fi
    if [[ "${comment_review_id}" != "${pending_review_id}" ]]; then
        printf '%s\n' "Error: pr_review_reply: thread_id ${thread_id} is not in your pending review for pull request ${number}; use comment_id for submitted threads"
        return 1
    fi

    local mutation_query="mutation(\$threadId: ID!, \$reviewId: ID!, \$body: String!) { addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: \$threadId, pullRequestReviewId: \$reviewId, body: \$body}) { comment { id fullDatabaseId body url state } } }"

    log "INFO" "pr_review_reply: pending thread ${thread_id} in review ${pending_review_id}"
    local mutation mutation_exit=0
    _gh_graphql_request mutation gh api graphql \
        -f "query=${mutation_query}" \
        -f "threadId=${thread_id}" \
        -f "reviewId=${pending_review_id}" \
        -f "body=${body}" || mutation_exit=$?
    if [[ ${mutation_exit} -ne 0 ]]; then
        if [[ ${mutation_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_reply: pending-thread reply failed: ${mutation}"
            return "${mutation_exit}"
        fi
        printf '%s\n' "Error: pr_review_reply: pending-thread reply failed: ${mutation}"
        return "${mutation_exit}"
    fi

    if ! printf '%s' "${mutation}" | jq -e '.data.addPullRequestReviewThreadReply.comment | type == "object"' >/dev/null 2>&1; then
        printf '%s\n' "Error: pr_review_reply: GitHub reported success for thread ${thread_id} but returned no comment payload; the reply may not have been created"
        return 1
    fi
    printf '%s\n' "${mutation}"
}
