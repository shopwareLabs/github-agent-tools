#!/usr/bin/env bash
# Normalized review and thread JSON for gh-tooling MCP servers
# Normalized identifiers are strings; database IDs exceed 32 bits.

# jq projection onto the one normalized review comment shape; each source
# adapter maps its own fields onto these keys first.
_GH_NORMALIZED_COMMENT_JQ='def normalized_comment: {comment_id: .comment_id, id: .id, path: .path, line: .line, start_line: .start_line, original_line: .original_line, original_start_line: .original_start_line, side: .side, start_side: .start_side, body: .body, commit_id: .commit_id, original_commit_id: .original_commit_id, url: .url, author: .author, in_reply_to_id: .in_reply_to_id, state: .state, outdated: .outdated};'

#######################################
# Read one REST pull request review object on stdin and write the normalized
# JSON on stdout.
# Outputs:
#   The normalized review JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_rest_review() {
    jq -c '{
        review_id: (if .id == null then null else (.id | tostring) end),
        id: (.node_id // null),
        state: (.state // null),
        body: (.body // null),
        commit_id: (.commit_id // null),
        url: (.html_url // null),
        author: (.user.login // null)
    }'
}

#######################################
# Read one GraphQL PullRequestReview node on stdin and write the normalized
# JSON on stdout.
# Outputs:
#   The normalized review JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_graphql_review() {
    jq -c '{
        review_id: (if .fullDatabaseId == null then null else (.fullDatabaseId | tostring) end),
        id: (.id // null),
        state: (.state // null),
        body: (.body // null),
        commit_id: (.commit.oid // null),
        url: (.url // null),
        author: (.author.login // null)
    }'
}

#######################################
# Normalize one REST pull request review comment. Read the comment object on
# stdin and write the normalized JSON on stdout. Use the PR-wide comments
# endpoint; the review-scoped endpoint returns null anchors.
# Outputs:
#   The normalized comment JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_rest_review_comment() {
    jq -c "${_GH_NORMALIZED_COMMENT_JQ}"'
        {
            comment_id: (if .id == null then null else (.id | tostring) end),
            id: (.node_id // null),
            path: (.path // null),
            line: (.line // null),
            start_line: (.start_line // null),
            original_line: (.original_line // null),
            original_start_line: (.original_start_line // null),
            side: (.side // null),
            start_side: (.start_side // null),
            body: (.body // null),
            commit_id: (.commit_id // null),
            original_commit_id: (.original_commit_id // null),
            url: (.html_url // null),
            author: (.user.login // null),
            in_reply_to_id: (if .in_reply_to_id == null then null else (.in_reply_to_id | tostring) end),
            state: null,
            outdated: null
        }
        | normalized_comment
    '
}

#######################################
# Normalize one GraphQL PullRequestReviewThread node, including its first
# page of comments. Read the thread node on stdin and write the normalized
# JSON on stdout. A single-line thread reports startLine equal to line; the
# normalized start_line and start_side are null then. A comment's start_side
# is null when its start_line is null.
# Outputs:
#   The normalized thread JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_graphql_review_thread() {
    jq -c "${_GH_NORMALIZED_COMMENT_JQ}"'
        . as $thread
        | ($thread.startLine != null and $thread.startLine != $thread.line) as $has_start
        | {
            thread_id: ($thread.id // null),
            path: ($thread.path // null),
            line: ($thread.line // null),
            start_line: (if $has_start then $thread.startLine else null end),
            original_line: ($thread.originalLine // null),
            original_start_line: ($thread.originalStartLine // null),
            side: ($thread.diffSide // null),
            start_side: (if $has_start then ($thread.startDiffSide // null) else null end),
            is_resolved: $thread.isResolved,
            is_outdated: $thread.isOutdated,
            resolved_by: ($thread.resolvedBy.login // null),
            subject_type: ($thread.subjectType // null),
            comments: [
                $thread.comments.nodes[]
                | {
                    comment_id: (if .fullDatabaseId == null then null else (.fullDatabaseId | tostring) end),
                    id: (.id // null),
                    path: (.path // null),
                    line: (.line // null),
                    start_line: (.startLine // null),
                    original_line: (.originalLine // null),
                    original_start_line: (.originalStartLine // null),
                    side: ($thread.diffSide // null),
                    start_side: (if .startLine != null then ($thread.startDiffSide // null) else null end),
                    body: (.body // null),
                    commit_id: (.commit.oid // null),
                    original_commit_id: (.originalCommit.oid // null),
                    url: (.url // null),
                    author: (.author.login // null),
                    in_reply_to_id: (if .replyTo == null or .replyTo.fullDatabaseId == null then null else (.replyTo.fullDatabaseId | tostring) end),
                    state: (.state // null),
                    outdated: .outdated
                }
                | normalized_comment
            ]
        }
    '
}

#######################################
# Fetch the viewer's pending review for a pull request together with the pull
# request node ID and head SHA. The reviews query filters to PENDING; GitHub
# permits one pending review per user per pull request. `review` is null when
# no pending review exists.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the lookup JSON or a problem,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to {pull_request_id, head_ref_oid, review} on
#   success or a problem description on failure.
# Returns:
#   0 on success; 2 when the GraphQL command failed; 1 when the response
#   carried GraphQL errors or was malformed.
#######################################
_gh_pending_review_fetch() {
    local __gh_prf_var="$1" __gh_prf_repo="$2" __gh_prf_number="$3"
    local __gh_prf_owner="${__gh_prf_repo%%/*}" __gh_prf_name="${__gh_prf_repo##*/}"
    local __gh_prf_resp __gh_prf_exit=0

    # shellcheck disable=SC2016  # GraphQL variables, not shell vars
    _gh_graphql_request __gh_prf_resp gh api graphql \
        -f 'query=query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { id headRefOid reviews(states: [PENDING], first: 1) { nodes { id fullDatabaseId state body commit { oid } url author { login } } } } } }' \
        -f "owner=${__gh_prf_owner}" \
        -f "name=${__gh_prf_name}" \
        -F "number=${__gh_prf_number}" || __gh_prf_exit=$?
    if [[ ${__gh_prf_exit} -ne 0 ]]; then
        printf -v "${__gh_prf_var}" '%s' "pending review lookup failed: ${__gh_prf_resp}"
        return "${__gh_prf_exit}"
    fi

    local __gh_prf_pr_id __gh_prf_head __gh_prf_nodes
    if ! __gh_prf_pr_id=$(printf '%s' "${__gh_prf_resp}" | jq -er '.data.repository.pullRequest.id | strings | select(length > 0)' 2>/dev/null) \
        || ! __gh_prf_head=$(printf '%s' "${__gh_prf_resp}" | jq -er '.data.repository.pullRequest.headRefOid | strings | select(length > 0)' 2>/dev/null) \
        || ! __gh_prf_nodes=$(printf '%s' "${__gh_prf_resp}" | jq -ce '.data.repository.pullRequest.reviews.nodes | if type == "array" then . else error("not an array") end' 2>/dev/null); then
        printf -v "${__gh_prf_var}" '%s' "unexpected response from GitHub for the pending reviews"
        return 1
    fi

    local __gh_prf_review="null"
    # shellcheck disable=SC2312  # the JSON was produced by jq above
    if [[ $(printf '%s' "${__gh_prf_nodes}" | jq 'length') -gt 0 ]]; then
        local __gh_prf_node __gh_prf_norm
        __gh_prf_node=$(printf '%s' "${__gh_prf_nodes}" | jq -c '.[0]')
        if ! __gh_prf_norm=$(printf '%s' "${__gh_prf_node}" | _gh_normalize_graphql_review 2>/dev/null); then
            printf -v "${__gh_prf_var}" '%s' "unexpected response from GitHub for the pending reviews"
            return 1
        fi
        __gh_prf_review="${__gh_prf_norm}"
    fi

    local __gh_prf_result
    __gh_prf_result=$(jq -nc --arg pr_id "${__gh_prf_pr_id}" --arg head_oid "${__gh_prf_head}" --argjson review "${__gh_prf_review}" \
        '{pull_request_id: $pr_id, head_ref_oid: $head_oid, review: $review}')
    printf -v "${__gh_prf_var}" '%s' "${__gh_prf_result}"
}

#######################################
# Normalize each item of a JSON array with a normalizer function and write the
# resulting array to the caller's variable.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the normalized array, or the
#      failing index on failure,
#   $2 JSON array text,
#   $3 normalizer function that reads one item on stdin.
# Outputs:
#   Nothing on stdout; sets $1.
# Returns:
#   0 on success; 1 when the normalizer rejects an item.
#######################################
_gh_normalize_array() {
    local __gh_na_var="$1" __gh_na_raw="$2" __gh_na_normalizer="$3"
    local __gh_na_result='[]' __gh_na_count __gh_na_i=0

    __gh_na_count=$(jq 'length' <<< "${__gh_na_raw}")
    while [[ ${__gh_na_i} -lt ${__gh_na_count} ]]; do
        local __gh_na_item __gh_na_norm
        __gh_na_item=$(jq -c ".[${__gh_na_i}]" <<< "${__gh_na_raw}")
        if ! __gh_na_norm=$(printf '%s' "${__gh_na_item}" | "${__gh_na_normalizer}" 2>/dev/null); then
            printf -v "${__gh_na_var}" '%s' "${__gh_na_i}"
            return 1
        fi
        __gh_na_result=$(jq -c --argjson item "${__gh_na_norm}" '. + [$item]' <<< "${__gh_na_result}")
        __gh_na_i=$((__gh_na_i + 1))
    done
    printf -v "${__gh_na_var}" '%s' "${__gh_na_result}"
}
