#!/usr/bin/env bash
# PR review thread read tool for gh-tooling MCP server
# Tools: pr_threads


# jq projection for one paginated connection page; a missing hasNextPage must
# fail instead of reading as false and silently truncating the list.
# shellcheck disable=SC2016  # jq variables, not shell vars
_GH_THREADS_CONNECTION_JQ='def connection_page($c; $label): if ($c | type) != "object" or ($c.nodes | type) != "array" or ($c.pageInfo | type) != "object" or ($c.pageInfo.hasNextPage | type) != "boolean" then error($label) else {nodes: $c.nodes, has_next: $c.pageInfo.hasNextPage, end_cursor: ($c.pageInfo.endCursor // "")} end;'
#######################################
# Fetch the remaining comment pages of one review thread.
# The first 100 comments arrive with the thread page; when GitHub reports more,
# this reads them through node(id: $threadId) until the connection ends or its
# 50-page cap is reached. The completed thread object is returned with every
# comment merged into comments.nodes, ready for normalization.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the thread JSON or a problem,
#   $2 raw PullRequestReviewThread JSON object,
#   $3 GraphQL query for one comments page.
# Outputs:
#   Nothing on stdout; sets $1 to the completed thread object on success or a
#   problem description on failure.
# Returns:
#   0 on success; 2 when a page fetch command failed; 1 on a malformed page or
#   the 50-page cap.
#######################################
_gh_threads_complete_comments() {
    local __gh_tc_var="$1" __gh_tc_thread="$2" __gh_tc_query="$3"

    local __gh_tc_page_json __gh_tc_thread_id __gh_tc_comments
    local __gh_tc_has_next __gh_tc_cursor __gh_tc_page=1

    if ! __gh_tc_page_json=$(printf '%s' "${__gh_tc_thread}" | jq -c "${_GH_THREADS_CONNECTION_JQ}"'
        . as $thread
        | if ($thread.id | type) != "string" or ($thread.id | length) == 0
          then error("malformed thread")
          else connection_page($thread.comments; "malformed thread") + {id: $thread.id} end
    ' 2>/dev/null); then
        printf -v "${__gh_tc_var}" '%s' "unexpected response from GitHub for a review thread"
        return 1
    fi

    __gh_tc_thread_id=$(printf '%s' "${__gh_tc_page_json}" | jq -r '.id')
    __gh_tc_comments=$(printf '%s' "${__gh_tc_page_json}" | jq -c '.nodes')
    __gh_tc_has_next=$(printf '%s' "${__gh_tc_page_json}" | jq -r '.has_next')
    __gh_tc_cursor=$(printf '%s' "${__gh_tc_page_json}" | jq -r '.end_cursor')

    while [[ "${__gh_tc_has_next}" == "true" ]]; do
        if [[ ${__gh_tc_page} -ge 50 ]]; then
            printf -v "${__gh_tc_var}" '%s' \
                "comment pagination for thread ${__gh_tc_thread_id} reached the 50-page limit"
            return 1
        fi
        __gh_tc_page=$((__gh_tc_page + 1))

        local __gh_tc_resp __gh_tc_exit=0
        _gh_graphql_request __gh_tc_resp gh api graphql \
            -f "query=${__gh_tc_query}" \
            -f "threadId=${__gh_tc_thread_id}" \
            -f "commentsCursor=${__gh_tc_cursor}" || __gh_tc_exit=$?
        if [[ ${__gh_tc_exit} -ne 0 ]]; then
            printf -v "${__gh_tc_var}" '%s' \
                "reading comment page ${__gh_tc_page} of thread ${__gh_tc_thread_id} failed: ${__gh_tc_resp}"
            return "${__gh_tc_exit}"
        fi

        if ! __gh_tc_page_json=$(printf '%s' "${__gh_tc_resp}" | jq -c "${_GH_THREADS_CONNECTION_JQ}"'
            .data.node.comments as $c
            | connection_page($c; "malformed comments page")
        ' 2>/dev/null); then
            printf -v "${__gh_tc_var}" '%s' \
                "unexpected response from GitHub for comment page ${__gh_tc_page} of thread ${__gh_tc_thread_id}"
            return 1
        fi

        # Accumulated JSON goes to jq on stdin: as an argument, a large thread
        # exceeds the system's size limit and jq never runs.
        __gh_tc_comments=$(jq -cs '.[0] + .[1].nodes' \
            <<< "${__gh_tc_comments}"$'\n'"${__gh_tc_page_json}")
        __gh_tc_has_next=$(printf '%s' "${__gh_tc_page_json}" | jq -r '.has_next')
        __gh_tc_cursor=$(printf '%s' "${__gh_tc_page_json}" | jq -r '.end_cursor')
    done

    __gh_tc_thread=$(jq -cs '.[1] as $comments | .[0] | .comments.nodes = $comments' \
        <<< "${__gh_tc_thread}"$'\n'"${__gh_tc_comments}")
    printf -v "${__gh_tc_var}" '%s' "${__gh_tc_thread}"
}

#######################################
# Fetch every review thread of a pull request, including pending threads.
# Thread pages and each thread's comment connection page independently. Both
# have a 50-page cap; a connection that still reports more at that point is a
# failure, never a truncated result.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the raw thread array or a
#   problem description,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to a JSON array of raw PullRequestReviewThread
#   objects (with all comment pages merged) on success.
# Returns:
#   0 on success; 2 when a page fetch command failed; 1 on a malformed page or
#   the 50-page cap.
#######################################
_gh_threads_fetch_raw() {
    local __gh_tf_var="$1" __gh_tf_repo="$2" __gh_tf_number="$3"
    local __gh_tf_owner="${__gh_tf_repo%%/*}"
    local __gh_tf_name="${__gh_tf_repo##*/}"

    local __gh_tf_comment_fields='fragment ThreadCommentFields on PullRequestReviewComment { id fullDatabaseId path line startLine originalLine originalStartLine body commit { oid } originalCommit { oid } url author { login } replyTo { fullDatabaseId } state outdated }'
    local __gh_tf_threads_query="query(\$owner: String!, \$name: String!, \$number: Int!, \$threadsCursor: String) { repository(owner: \$owner, name: \$name) { pullRequest(number: \$number) { reviewThreads(first: 100, after: \$threadsCursor) { nodes { id path line startLine originalLine originalStartLine diffSide startDiffSide isResolved isOutdated resolvedBy { login } subjectType comments(first: 100) { nodes { ...ThreadCommentFields } pageInfo { hasNextPage endCursor } } } pageInfo { hasNextPage endCursor } } } } } ${__gh_tf_comment_fields}"
    local __gh_tf_comments_query="query(\$threadId: ID!, \$commentsCursor: String!) { node(id: \$threadId) { ... on PullRequestReviewThread { comments(first: 100, after: \$commentsCursor) { nodes { ...ThreadCommentFields } pageInfo { hasNextPage endCursor } } } } } ${__gh_tf_comment_fields}"

    local __gh_tf_threads='[]' __gh_tf_after='' __gh_tf_page=1

    while :; do
        local -a __gh_tf_cmd=(gh api graphql
            -f "query=${__gh_tf_threads_query}"
            -f "owner=${__gh_tf_owner}"
            -f "name=${__gh_tf_name}"
            -F "number=${__gh_tf_number}")
        [[ -n "${__gh_tf_after}" ]] && __gh_tf_cmd+=(-f "threadsCursor=${__gh_tf_after}")

        local __gh_tf_resp __gh_tf_exit=0 __gh_tf_page_json
        _gh_graphql_request __gh_tf_resp "${__gh_tf_cmd[@]}" || __gh_tf_exit=$?
        if [[ ${__gh_tf_exit} -ne 0 ]]; then
            printf -v "${__gh_tf_var}" '%s' "review threads query failed: ${__gh_tf_resp}"
            return "${__gh_tf_exit}"
        fi

        if ! __gh_tf_page_json=$(printf '%s' "${__gh_tf_resp}" | jq -c "${_GH_THREADS_CONNECTION_JQ}"'
            .data.repository.pullRequest.reviewThreads as $c
            | connection_page($c; "malformed review threads page")
        ' 2>/dev/null); then
            printf -v "${__gh_tf_var}" '%s' \
                "unexpected response from GitHub for review threads page ${__gh_tf_page}"
            return 1
        fi

        local __gh_tf_nodes __gh_tf_count __gh_tf_i=0
        __gh_tf_nodes=$(printf '%s' "${__gh_tf_page_json}" | jq -c '.nodes')
        __gh_tf_count=$(printf '%s' "${__gh_tf_nodes}" | jq 'length')
        while [[ ${__gh_tf_i} -lt ${__gh_tf_count} ]]; do
            local __gh_tf_thread __gh_tf_merged __gh_tf_complete_exit=0
            __gh_tf_thread=$(printf '%s' "${__gh_tf_nodes}" | jq -c ".[${__gh_tf_i}]")
            _gh_threads_complete_comments __gh_tf_merged \
                "${__gh_tf_thread}" "${__gh_tf_comments_query}" || __gh_tf_complete_exit=$?
            if [[ ${__gh_tf_complete_exit} -ne 0 ]]; then
                printf -v "${__gh_tf_var}" '%s' "${__gh_tf_merged}"
                return "${__gh_tf_complete_exit}"
            fi
            __gh_tf_threads=$(jq -cs '.[0] + [.[1]]' \
                <<< "${__gh_tf_threads}"$'\n'"${__gh_tf_merged}")
            __gh_tf_i=$((__gh_tf_i + 1))
        done

        local __gh_tf_has_next __gh_tf_cursor
        __gh_tf_has_next=$(printf '%s' "${__gh_tf_page_json}" | jq -r '.has_next')
        __gh_tf_cursor=$(printf '%s' "${__gh_tf_page_json}" | jq -r '.end_cursor')
        [[ "${__gh_tf_has_next}" == "true" ]] || break
        if [[ ${__gh_tf_page} -ge 50 ]]; then
            printf -v "${__gh_tf_var}" '%s' \
                "review thread pagination reached the 50-page limit"
            return 1
        fi
        __gh_tf_page=$((__gh_tf_page + 1))
        __gh_tf_after="${__gh_tf_cursor}"
    done

    printf -v "${__gh_tf_var}" '%s' "${__gh_tf_threads}"
}

#######################################
# Read the PENDING comments of the viewer's pending review through the shared
# thread reader. Only comments in state PENDING belong to the pending review.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the normalized comment array
#      or a problem description,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to an array of normalized comments on success.
# Returns:
#   0 on success; 2 when a page fetch command failed; 1 on a malformed response
#   or a 50-page cap.
#######################################
_gh_threads_pending_comments() {
    local __gh_tpc_var="$1" __gh_tpc_repo="$2" __gh_tpc_number="$3"
    local __gh_tpc_raw __gh_tpc_exit=0

    _gh_threads_fetch_raw __gh_tpc_raw "${__gh_tpc_repo}" "${__gh_tpc_number}" || __gh_tpc_exit=$?
    if [[ ${__gh_tpc_exit} -ne 0 ]]; then
        printf -v "${__gh_tpc_var}" '%s' "pending review comment lookup failed: ${__gh_tpc_raw}"
        return "${__gh_tpc_exit}"
    fi

    local __gh_tpc_threads __gh_tpc_result
    if ! _gh_normalize_array __gh_tpc_threads "${__gh_tpc_raw}" _gh_normalize_graphql_review_thread; then
        printf -v "${__gh_tpc_var}" '%s' "unexpected response from GitHub for the pending review threads"
        return 1
    fi
    __gh_tpc_result=$(jq -c '[.[].comments[] | select(.state == "PENDING")]' <<< "${__gh_tpc_threads}")
    printf -v "${__gh_tpc_var}" '%s' "${__gh_tpc_result}"
}

#######################################
# Get all review threads of a pull request, including pending review threads.
# Reads PullRequest.reviewThreads and returns one normalized thread object per
# conversation, comments merged across pages.
# Arguments:
#   $1 JSON arguments: number (required), repo / repository / owner+repo,
#      jq_filter, max_lines, suppress_errors, fallback.
# Outputs:
#   The normalized thread array JSON (after optional jq_filter/max_lines) on
#   stdout.
# Returns:
#   0 on success; otherwise 1, or 2 when a fetch command failed.
#######################################
tool_pr_threads() {
    local args="$1"

    local number jq_filter suppress_errors max_lines
    number=$(printf '%s' "${args}" | jq -r '.number // empty')
    jq_filter=$(printf '%s' "${args}" | jq -r '.jq_filter // empty')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')
    max_lines=$(printf '%s' "${args}" | jq -r '.max_lines // empty')

    if [[ -z "${number}" ]]; then
        printf '%s\n' "Error: number is required for pr_threads"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1
    _gh_validate_jq_filter "${jq_filter}" || return 1

    _gh_resolve_owner_repo_optional "${args}" || return 1
    local effective_repo=""
    # shellcheck disable=SC2154  # _GH_OWNER and _GH_REPO are set by _gh_resolve_owner_repo_optional
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    # No _gh_validate_repo: the repo reaches gh only as GraphQL variables, so a
    # malformed value is a loud GitHub error and cannot steer a path.
    _gh_require_repo "${effective_repo}" || return 1

    local raw_threads fetch_exit=0
    _gh_threads_fetch_raw raw_threads "${effective_repo}" "${number}" || fetch_exit=$?
    if [[ ${fetch_exit} -ne 0 ]]; then
        if [[ ${fetch_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_threads: ${raw_threads}"
            return "${fetch_exit}"
        fi
        printf '%s\n' "Error: pr_threads: ${raw_threads}"
        return "${fetch_exit}"
    fi

    local normalized
    if ! _gh_normalize_array normalized "${raw_threads}" _gh_normalize_graphql_review_thread; then
        printf '%s\n' "Error: pr_threads: unexpected response from GitHub for review thread ${normalized}"
        return 1
    fi

    _gh_post_process "${normalized}" "${jq_filter}" "" 0 0 false false "${max_lines}" "" || return $?
}
