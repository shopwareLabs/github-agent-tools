#!/usr/bin/env bash
# PR review draft write tools and helpers for gh-tooling MCP server
# Tools: pr_review_draft, pr_review_delete

#######################################
# Read the pull request node ID, head SHA, and the viewer's pending review.
# The query is scoped to the pull request number, so a pending review read here
# belongs to that pull request. The review node is normalized with the shared
# review normalizer; `review` is null when the viewer has no pending review.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the lookup JSON or a problem,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to {pull_request_id, head_ref_oid, review} on
#   success.
# Returns:
#   0 on success; 2 when the GraphQL command failed; 1 when the response carried
#   GraphQL errors or was malformed.
#######################################
_gh_review_draft_fetch_pending() {
    local __gh_rdf_var="$1" __gh_rdf_repo="$2" __gh_rdf_number="$3"
    local __gh_rdf_owner="${__gh_rdf_repo%%/*}" __gh_rdf_name="${__gh_rdf_repo##*/}"
    local __gh_rdf_resp __gh_rdf_exit=0

    # shellcheck disable=SC2016  # GraphQL variables, not shell vars
    _gh_graphql_request __gh_rdf_resp gh api graphql \
        -f 'query=query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { id headRefOid reviews(states: [PENDING], first: 10) { nodes { id fullDatabaseId state body commit { oid } url author { login } } } } } }' \
        -f "owner=${__gh_rdf_owner}" \
        -f "name=${__gh_rdf_name}" \
        -F "number=${__gh_rdf_number}" || __gh_rdf_exit=$?
    if [[ ${__gh_rdf_exit} -ne 0 ]]; then
        printf -v "${__gh_rdf_var}" '%s' "pending review lookup failed: ${__gh_rdf_resp}"
        return "${__gh_rdf_exit}"
    fi

    local __gh_rdf_pr_id __gh_rdf_head __gh_rdf_nodes
    if ! __gh_rdf_pr_id=$(printf '%s' "${__gh_rdf_resp}" | jq -er '.data.repository.pullRequest.id | strings | select(length > 0)' 2>/dev/null) \
        || ! __gh_rdf_head=$(printf '%s' "${__gh_rdf_resp}" | jq -er '.data.repository.pullRequest.headRefOid | strings | select(length > 0)' 2>/dev/null) \
        || ! __gh_rdf_nodes=$(printf '%s' "${__gh_rdf_resp}" | jq -ce '.data.repository.pullRequest.reviews.nodes | if type == "array" then . else error("not an array") end' 2>/dev/null); then
        printf -v "${__gh_rdf_var}" '%s' "unexpected response from GitHub for the pending review"
        return 1
    fi

    local __gh_rdf_review="null"
    if [[ $(printf '%s' "${__gh_rdf_nodes}" | jq 'length') -gt 0 ]]; then
        local __gh_rdf_node __gh_rdf_norm
        if ! __gh_rdf_node=$(printf '%s' "${__gh_rdf_nodes}" | jq -ce '.[0]' 2>/dev/null); then
            printf -v "${__gh_rdf_var}" '%s' "unexpected response from GitHub for the pending review"
            return 1
        fi
        if ! __gh_rdf_norm=$(printf '%s' "${__gh_rdf_node}" | _gh_normalize_graphql_review 2>/dev/null); then
            printf -v "${__gh_rdf_var}" '%s' "unexpected response from GitHub for the pending review"
            return 1
        fi
        if ! printf '%s' "${__gh_rdf_norm}" | jq -e '.state == "PENDING"' >/dev/null 2>&1; then
            printf -v "${__gh_rdf_var}" '%s' "unexpected response from GitHub for the pending review"
            return 1
        fi
        __gh_rdf_review="${__gh_rdf_norm}"
    fi

    local __gh_rdf_result
    if ! __gh_rdf_result=$(jq -nc --arg pr_id "${__gh_rdf_pr_id}" --arg head_oid "${__gh_rdf_head}" --argjson review "${__gh_rdf_review}" \
        '{pull_request_id: $pr_id, head_ref_oid: $head_oid, review: $review}' 2>/dev/null); then
        printf -v "${__gh_rdf_var}" '%s' "could not build the pending review lookup result"
        return 1
    fi
    printf -v "${__gh_rdf_var}" '%s' "${__gh_rdf_result}"
}

#######################################
# Fetch the remaining comment pages of one review thread. The first 100
# comments arrive with the thread page; when GitHub reports more, this reads
# them through node(id: $threadId) until the connection ends or its 50-page cap
# is reached. The completed thread object is returned with every comment merged
# into comments.nodes, ready for normalization.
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
#   0 on success; 2 when a page fetch failed; 1 on a malformed page or cap.
#######################################
_gh_review_draft_complete_thread() {
    local __gh_rdc_var="$1" __gh_rdc_thread="$2" __gh_rdc_query="$3"

    local __gh_rdc_page_json __gh_rdc_thread_id __gh_rdc_comments
    local __gh_rdc_has_next __gh_rdc_cursor __gh_rdc_page=1

    if ! __gh_rdc_page_json=$(printf '%s' "${__gh_rdc_thread}" | jq -c '
        . as $thread
        | if ($thread.comments | type) != "object"
             or ($thread.comments.nodes | type) != "array"
             or ($thread.comments.pageInfo | type) != "object"
             or ($thread.comments.pageInfo.hasNextPage | type) != "boolean"
             or ($thread.id | type) != "string" or ($thread.id | length) == 0
          then error("malformed thread")
          else {
              id: $thread.id,
              nodes: $thread.comments.nodes,
              has_next: $thread.comments.pageInfo.hasNextPage,
              end_cursor: ($thread.comments.pageInfo.endCursor // "")
          } end
    ' 2>/dev/null); then
        printf -v "${__gh_rdc_var}" '%s' "unexpected response from GitHub for a review thread"
        return 1
    fi

    __gh_rdc_thread_id=$(printf '%s' "${__gh_rdc_page_json}" | jq -r '.id')
    __gh_rdc_comments=$(printf '%s' "${__gh_rdc_page_json}" | jq -c '.nodes')
    __gh_rdc_has_next=$(printf '%s' "${__gh_rdc_page_json}" | jq -r '.has_next')
    __gh_rdc_cursor=$(printf '%s' "${__gh_rdc_page_json}" | jq -r '.end_cursor')

    while [[ "${__gh_rdc_has_next}" == "true" ]]; do
        if [[ ${__gh_rdc_page} -ge 50 ]]; then
            printf -v "${__gh_rdc_var}" '%s' \
                "comment pagination for thread ${__gh_rdc_thread_id} reached the 50-page limit"
            return 1
        fi
        __gh_rdc_page=$((__gh_rdc_page + 1))

        local __gh_rdc_resp __gh_rdc_exit=0
        _gh_graphql_request __gh_rdc_resp gh api graphql \
            -f "query=${__gh_rdc_query}" \
            -f "threadId=${__gh_rdc_thread_id}" \
            -f "commentsCursor=${__gh_rdc_cursor}" || __gh_rdc_exit=$?
        if [[ ${__gh_rdc_exit} -ne 0 ]]; then
            printf -v "${__gh_rdc_var}" '%s' \
                "reading comment page ${__gh_rdc_page} of thread ${__gh_rdc_thread_id} failed: ${__gh_rdc_resp}"
            return 2
        fi

        if ! __gh_rdc_page_json=$(printf '%s' "${__gh_rdc_resp}" | jq -c '
            .data.node.comments as $c
            | if ($c | type) != "object"
                 or ($c.nodes | type) != "array"
                 or ($c.pageInfo | type) != "object"
                 or ($c.pageInfo.hasNextPage | type) != "boolean"
              then error("malformed comments page")
              else {
                  nodes: $c.nodes,
                  has_next: $c.pageInfo.hasNextPage,
                  end_cursor: ($c.pageInfo.endCursor // "")
              } end
        ' 2>/dev/null); then
            printf -v "${__gh_rdc_var}" '%s' \
                "unexpected response from GitHub for comment page ${__gh_rdc_page} of thread ${__gh_rdc_thread_id}"
            return 1
        fi

        if ! __gh_rdc_comments=$(jq -c --argjson more \
            "$(printf '%s' "${__gh_rdc_page_json}" | jq -c '.nodes')" \
            '. + $more' <<< "${__gh_rdc_comments}" 2>/dev/null); then
            printf -v "${__gh_rdc_var}" '%s' \
                "could not merge comment page ${__gh_rdc_page} of thread ${__gh_rdc_thread_id}"
            return 1
        fi
        __gh_rdc_has_next=$(printf '%s' "${__gh_rdc_page_json}" | jq -r '.has_next')
        __gh_rdc_cursor=$(printf '%s' "${__gh_rdc_page_json}" | jq -r '.end_cursor')
    done

    if ! __gh_rdc_thread=$(jq -c --argjson comments "${__gh_rdc_comments}" \
        '.comments.nodes = $comments' <<< "${__gh_rdc_thread}" 2>/dev/null); then
        printf -v "${__gh_rdc_var}" '%s' \
            "could not attach comments to review thread ${__gh_rdc_thread_id}"
        return 1
    fi
    printf -v "${__gh_rdc_var}" '%s' "${__gh_rdc_thread}"
}

#######################################
# Read the PENDING comments of the viewer's pending review. Review threads
# carry the diff sides and comment states; only comments in state PENDING
# belong to the pending review. Thread pages and each thread's comments page
# independently at 100 items per page with a 50-page cap per connection; a
# connection that still reports more at the cap is a failure, never a truncated
# result.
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
#   0 on success; 2 when a page fetch failed; 1 on malformed input or a cap.
#######################################
_gh_review_draft_pending_comments() {
    local __gh_rdpc_var="$1" __gh_rdpc_repo="$2" __gh_rdpc_number="$3"
    local __gh_rdpc_owner="${__gh_rdpc_repo%%/*}" __gh_rdpc_name="${__gh_rdpc_repo##*/}"
    local __gh_rdpc_comment_fields='fragment ThreadCommentFields on PullRequestReviewComment { id fullDatabaseId path line startLine originalLine originalStartLine body commit { oid } originalCommit { oid } url author { login } replyTo { fullDatabaseId } state outdated }'
    local __gh_rdpc_threads_query="query(\$owner: String!, \$name: String!, \$number: Int!, \$threadsCursor: String) { repository(owner: \$owner, name: \$name) { pullRequest(number: \$number) { reviewThreads(first: 100, after: \$threadsCursor) { nodes { id path line startLine originalLine originalStartLine diffSide startDiffSide isResolved isOutdated resolvedBy { login } subjectType comments(first: 100) { nodes { ...ThreadCommentFields } pageInfo { hasNextPage endCursor } } } pageInfo { hasNextPage endCursor } } } } } ${__gh_rdpc_comment_fields}"
    local __gh_rdpc_comments_query="query(\$threadId: ID!, \$commentsCursor: String!) { node(id: \$threadId) { ... on PullRequestReviewThread { comments(first: 100, after: \$commentsCursor) { nodes { ...ThreadCommentFields } pageInfo { hasNextPage endCursor } } } } } ${__gh_rdpc_comment_fields}"

    local __gh_rdpc_comments='[]' __gh_rdpc_after='' __gh_rdpc_page=1
    while :; do
        local -a __gh_rdpc_cmd=(gh api graphql
            -f "query=${__gh_rdpc_threads_query}"
            -f "owner=${__gh_rdpc_owner}"
            -f "name=${__gh_rdpc_name}"
            -F "number=${__gh_rdpc_number}")
        [[ -n "${__gh_rdpc_after}" ]] && __gh_rdpc_cmd+=(-f "threadsCursor=${__gh_rdpc_after}")

        local __gh_rdpc_resp __gh_rdpc_exit=0 __gh_rdpc_page_json
        _gh_graphql_request __gh_rdpc_resp "${__gh_rdpc_cmd[@]}" || __gh_rdpc_exit=$?
        if [[ ${__gh_rdpc_exit} -ne 0 ]]; then
            printf -v "${__gh_rdpc_var}" '%s' "pending review comment lookup failed: ${__gh_rdpc_resp}"
            return 2
        fi
        if ! __gh_rdpc_page_json=$(printf '%s' "${__gh_rdpc_resp}" | jq -c '
            .data.repository.pullRequest.reviewThreads as $c
            | if ($c | type) != "object"
                 or ($c.nodes | type) != "array"
                 or ($c.pageInfo | type) != "object"
                 or ($c.pageInfo.hasNextPage | type) != "boolean"
              then error("malformed review threads page")
              else {
                  nodes: $c.nodes,
                  has_next: $c.pageInfo.hasNextPage,
                  end_cursor: ($c.pageInfo.endCursor // "")
              } end
        ' 2>/dev/null); then
            printf -v "${__gh_rdpc_var}" '%s' "unexpected response from GitHub for review threads page ${__gh_rdpc_page}"
            return 1
        fi

        local __gh_rdpc_nodes __gh_rdpc_count __gh_rdpc_i=0
        __gh_rdpc_nodes=$(printf '%s' "${__gh_rdpc_page_json}" | jq -c '.nodes')
        __gh_rdpc_count=$(printf '%s' "${__gh_rdpc_nodes}" | jq 'length')
        while [[ ${__gh_rdpc_i} -lt ${__gh_rdpc_count} ]]; do
            local __gh_rdpc_thread __gh_rdpc_complete __gh_rdpc_norm
            local __gh_rdpc_has_pending __gh_rdpc_has_more __gh_rdpc_complete_exit=0
            __gh_rdpc_thread=$(printf '%s' "${__gh_rdpc_nodes}" | jq -c ".[${__gh_rdpc_i}]")
            __gh_rdpc_has_pending=$(printf '%s' "${__gh_rdpc_thread}" | jq -r '[.comments.nodes[]? | select(.state == "PENDING")] | length > 0' 2>/dev/null) || __gh_rdpc_has_pending=false
            __gh_rdpc_has_more=$(printf '%s' "${__gh_rdpc_thread}" | jq -r '.comments.pageInfo.hasNextPage // false' 2>/dev/null) || __gh_rdpc_has_more=false
            if [[ "${__gh_rdpc_has_pending}" == "true" || "${__gh_rdpc_has_more}" == "true" ]]; then
                _gh_review_draft_complete_thread __gh_rdpc_complete "${__gh_rdpc_thread}" "${__gh_rdpc_comments_query}" || __gh_rdpc_complete_exit=$?
                if [[ ${__gh_rdpc_complete_exit} -ne 0 ]]; then
                    printf -v "${__gh_rdpc_var}" '%s' "${__gh_rdpc_complete}"
                    if [[ ${__gh_rdpc_complete_exit} -eq 2 ]]; then
                        return 2
                    fi
                    return 1
                fi
                if ! __gh_rdpc_norm=$(printf '%s' "${__gh_rdpc_complete}" | _gh_normalize_graphql_review_thread 2>/dev/null); then
                    printf -v "${__gh_rdpc_var}" '%s' "unexpected response from GitHub for a pending review thread"
                    return 1
                fi
                if ! __gh_rdpc_comments=$(jq -c --argjson thread "${__gh_rdpc_norm}" \
                    '. + ($thread.comments | map(select(.state == "PENDING")))' <<< "${__gh_rdpc_comments}" 2>/dev/null); then
                    printf -v "${__gh_rdpc_var}" '%s' "could not collect pending review comments"
                    return 1
                fi
            fi
            __gh_rdpc_i=$((__gh_rdpc_i + 1))
        done

        local __gh_rdpc_has_next __gh_rdpc_cursor
        __gh_rdpc_has_next=$(printf '%s' "${__gh_rdpc_page_json}" | jq -r '.has_next')
        __gh_rdpc_cursor=$(printf '%s' "${__gh_rdpc_page_json}" | jq -r '.end_cursor')
        [[ "${__gh_rdpc_has_next}" == "true" ]] || break
        if [[ ${__gh_rdpc_page} -ge 50 ]]; then
            printf -v "${__gh_rdpc_var}" '%s' "pending review thread pagination reached the 50-page limit"
            return 1
        fi
        __gh_rdpc_page=$((__gh_rdpc_page + 1))
        __gh_rdpc_after="${__gh_rdpc_cursor}"
    done

    printf -v "${__gh_rdpc_var}" '%s' "${__gh_rdpc_comments}"
}

#######################################
# Validate new draft comment anchors against the PR head with the shared
# anchor helper. The report keeps one result per comment; any invalid or
# unknown result refuses the write with that report.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives an error message,
#   $2 repository in owner/repo format,
#   $3 pull request number,
#   $4 new comments as a JSON array.
# Outputs:
#   Nothing on stdout; sets $1 to an error message on failure.
# Returns:
#   0 when every anchor is valid; 2 when the PR head or files fetch failed;
#   1 when the input is malformed or any anchor is invalid or unknown.
#######################################
_gh_review_draft_validate_new() {
    local __gh_rdv_var="$1" __gh_rdv_repo="$2" __gh_rdv_number="$3" __gh_rdv_comments="$4"
    local __gh_rdv_fetch __gh_rdv_exit=0

    _gh_pr_anchor_fetch __gh_rdv_fetch "${__gh_rdv_repo}" "${__gh_rdv_number}" || __gh_rdv_exit=$?
    if [[ ${__gh_rdv_exit} -ne 0 ]]; then
        printf -v "${__gh_rdv_var}" '%s' "${__gh_rdv_fetch}"
        return 2
    fi

    local __gh_rdv_head __gh_rdv_pages
    if ! __gh_rdv_head=$(printf '%s' "${__gh_rdv_fetch}" | jq -er '.head_sha // empty' 2>/dev/null) \
        || ! __gh_rdv_pages=$(printf '%s' "${__gh_rdv_fetch}" | jq -ce '.files_pages // empty' 2>/dev/null) \
        || [[ -z "${__gh_rdv_head}" || -z "${__gh_rdv_pages}" ]]; then
        printf -v "${__gh_rdv_var}" '%s' "malformed pull request validation input"
        return 1
    fi

    local __gh_rdv_report
    if ! _gh_pr_anchor_validate __gh_rdv_report "${__gh_rdv_head}" "${__gh_rdv_pages}" "${__gh_rdv_comments}"; then
        printf -v "${__gh_rdv_var}" '%s' "${__gh_rdv_report}"
        return 1
    fi
    if ! printf '%s' "${__gh_rdv_report}" | jq -e 'all(.results[]; .status == "valid")' >/dev/null 2>&1; then
        printf -v "${__gh_rdv_var}" '%s' "anchor validation refused the new comments; nothing was written: ${__gh_rdv_report}"
        return 1
    fi
}

#######################################
# Run one draft GraphQL mutation and require its payload object. The payload
# expression must resolve to an object with a non-empty id; a null or missing
# payload is a failure. On failure the error names the operation and draft id.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives an error message,
#   $2 operation label,
#   $3 draft review database id,
#   $4 jq expression for the payload object,
#   $5 suppress_errors flag (true or false),
#   $6 the tool arguments JSON, for fallback,
#   $7... the gh command and its arguments.
# Outputs:
#   Nothing on stdout; sets $1 to an error message on failure.
# Returns:
#   0 on success; 3 when a gh command failure was answered by fallback;
#   2 when the mutation failed without a fallback; 1 when the payload check
#   failed.
#######################################
_gh_review_draft_mutate() {
    local __gh_rdm_var="$1" __gh_rdm_op="$2" __gh_rdm_draft="$3" __gh_rdm_payload="$4"
    local __gh_rdm_suppress="$5" __gh_rdm_args="$6"
    shift 6
    local __gh_rdm_resp __gh_rdm_exit=0

    _gh_graphql_request __gh_rdm_resp "$@" || __gh_rdm_exit=$?
    if [[ ${__gh_rdm_exit} -ne 0 ]]; then
        if [[ ${__gh_rdm_exit} -eq 2 ]]; then
            _gh_print_fallback "${__gh_rdm_args}" && return 3
        fi
        if [[ "${__gh_rdm_suppress}" != "true" ]]; then
            printf -v "${__gh_rdm_var}" '%s' \
                "Error: pr_review_draft: ${__gh_rdm_op} failed for draft ${__gh_rdm_draft}: ${__gh_rdm_resp}; stopped without rollback"
        else
            printf -v "${__gh_rdm_var}" '%s' ""
        fi
        return 2
    fi
    if ! printf '%s' "${__gh_rdm_resp}" | jq -e "${__gh_rdm_payload} | type == \"object\" and (.id | type == \"string\" and length > 0)" >/dev/null 2>&1; then
        printf -v "${__gh_rdm_var}" '%s' \
            "Error: pr_review_draft: ${__gh_rdm_op} failed for draft ${__gh_rdm_draft}: GitHub returned no valid payload: ${__gh_rdm_resp}; stopped without rollback"
        return 1
    fi
}

#######################################
# Create or update the pending review draft on a pull request.
# Without an existing draft, a non-empty body creates one with all new comment
# threads in a single addPullRequestReview mutation. With an existing draft,
# mutations run in this order: body update, existing comment updates, new
# threads, deletions of comments missing from the input when delete_missing is
# true. Preflight validates the draft ownership, pending state, comment ids,
# input shapes, and new anchors before the first mutation. After mutations the
# normalized draft is re-read once and returned; a failed re-read reports the
# draft id and that writes were applied.
# Arguments:
#   $1 JSON arguments: number (required), review_id, body, comments,
#      delete_missing, repo / repository / owner+repo, suppress_errors, fallback.
# Outputs:
#   The normalized draft review JSON on stdout, or an error message.
# Returns:
#   0 on success; otherwise 1, or the failed fetch's exit status.
#######################################
tool_pr_review_draft() {
    local args="$1"

    local number review_id body body_present comments_json delete_missing repo suppress_errors
    number=$(printf '%s' "${args}" | jq -r '.number // empty')
    review_id=$(printf '%s' "${args}" | jq -r '.review_id // empty')
    delete_missing=$(printf '%s' "${args}" | jq -r '.delete_missing // false')
    repo=$(printf '%s' "${args}" | jq -r '.repo // empty')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')
    body_present=$(printf '%s' "${args}" | jq -r 'has("body") and (.body != null)')
    if ! body=$(printf '%s' "${args}" | jq -ej 'if has("body") and (.body != null) then .body else "" end | . + "x"' 2>/dev/null); then
        printf '%s\n' "Error: body must be a string for pr_review_draft"
        return 1
    fi
    body=${body%x}

    if [[ -z "${number}" ]]; then
        printf '%s\n' "Error: number is required for pr_review_draft"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1
    if [[ -n "${review_id}" ]]; then
        _gh_validate_number "${review_id}" "review_id" || return 1
    fi

    if ! comments_json=$(printf '%s' "${args}" | jq -ce 'if has("comments") and .comments != null then .comments else [] end' 2>/dev/null); then
        printf '%s\n' "Error: comments must be an array for pr_review_draft"
        return 1
    fi
    if ! printf '%s' "${comments_json}" | jq -e 'type == "array"' >/dev/null 2>&1; then
        printf '%s\n' "Error: comments must be an array for pr_review_draft"
        return 1
    fi
    if ! printf '%s' "${comments_json}" | jq -e '
        all(.[];
            type == "object"
            and (.body | type == "string" and length > 0)
            and (if has("comment_id") then (.comment_id | type == "number" or type == "string") and ((.comment_id | tostring) | length > 0) else true end)
        )' >/dev/null 2>&1 <<< "${comments_json}"; then
        printf '%s\n' "Error: pr_review_draft: each comment requires a non-empty body"
        return 1
    fi
    local bad_update
    bad_update=$(printf '%s' "${comments_json}" | jq -r '
        [.[] | select(has("comment_id"))
         | select(has("path") or has("line") or has("side") or has("start_line") or has("start_side"))
         | (.comment_id | tostring)][0] // empty')
    if [[ -n "${bad_update}" ]]; then
        printf '%s\n' "Error: pr_review_draft: comment_id ${bad_update} must not set anchor fields (path, line, side, start_line, start_side)"
        return 1
    fi
    if ! printf '%s' "${comments_json}" | jq -e '
        all(.[] | select(has("comment_id") | not);
            (.path | type == "string" and length > 0)
            and (.line | type == "number" and . == floor and . > 0)
            and ((has("side") | not) or .side == "LEFT" or .side == "RIGHT")
            and (if ((has("start_line") or has("start_side")) | not) then true
                 else (has("start_line") and has("start_side")
                       and (.start_line | type == "number" and . == floor and . > 0)
                       and (.start_side == "LEFT" or .start_side == "RIGHT")) end)
        )' >/dev/null 2>&1 <<< "${comments_json}"; then
        printf '%s\n' "Error: pr_review_draft: each new comment requires path, line, and body; start_line and start_side must be passed together"
        return 1
    fi
    local duplicate_id
    duplicate_id=$(printf '%s' "${comments_json}" | jq -r '
        [.[] | select(has("comment_id")) | (.comment_id | tostring)]
        | group_by(.) | map(select(length > 1)) | .[0][0] // empty')
    if [[ -n "${duplicate_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: comment_id ${duplicate_id} appears more than once"
        return 1
    fi

    local updates_json new_json
    updates_json=$(printf '%s' "${comments_json}" | jq -c '
        [.[] | select(has("comment_id")) | {comment_id: (.comment_id | tostring), body: .body}]')
    new_json=$(printf '%s' "${comments_json}" | jq -c '
        [.[] | select(has("comment_id") | not)
         | {path: .path, line: .line, side: (.side // "RIGHT"), body: .body,
            start_line: (.start_line // null), start_side: (.start_side // null)}]')

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local target_review="null" target_review_id="" target_node_id="" pr_id="" head_oid=""

    if [[ -n "${review_id}" ]]; then
        local review_out review_err review_exit=0
        _gh_command_output review_out review_err \
            gh api "repos/${effective_repo}/pulls/${number}/reviews/${review_id}" || review_exit=$?
        if [[ ${review_exit} -ne 0 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || \
                printf '%s\n' "Error: pr_review_draft: reading review ${review_id} on pull request ${number} failed: ${review_out}"
            return "${review_exit}"
        fi
        if ! jq -e 'type == "object"' >/dev/null 2>&1 <<< "${review_out}"; then
            printf '%s\n' "Error: pr_review_draft: unexpected response from GitHub for review ${review_id} on pull request ${number}"
            return 1
        fi
        local state
        state=$(jq -r '.state // ""' <<< "${review_out}" 2>/dev/null) || state=""
        if [[ "${state}" != "PENDING" ]]; then
            printf '%s\n' "Error: pr_review_draft: review ${review_id} on pull request ${number} is not PENDING (state: ${state:-missing}); nothing was changed"
            return 1
        fi
    fi

    local info info_exit=0
    _gh_review_draft_fetch_pending info "${effective_repo}" "${number}" || info_exit=$?
    if [[ ${info_exit} -ne 0 ]]; then
        if [[ ${info_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_draft: ${info}"
            return 1
        fi
        printf '%s\n' "Error: pr_review_draft: ${info}"
        return 1
    fi
    pr_id=$(jq -r '.pull_request_id // empty' <<< "${info}")
    head_oid=$(jq -r '.head_ref_oid // empty' <<< "${info}")
    target_review=$(jq -c '.review // null' <<< "${info}")

    if [[ -n "${review_id}" ]]; then
        local pending_db_id
        pending_db_id=$(jq -r '.review_id // empty' <<< "${target_review}")
        if [[ "${pending_db_id}" != "${review_id}" ]]; then
            printf '%s\n' "Error: pr_review_draft: review ${review_id} on pull request ${number} is not your pending review; nothing was changed"
            return 1
        fi
    fi

    # No pending review: apply the create rows of the draft state table.
    if [[ "${target_review}" == "null" ]]; then
        if [[ -z "${body}" ]]; then
            if [[ $(printf '%s' "${comments_json}" | jq 'length') -gt 0 ]]; then
                printf '%s\n' "Error: pr_review_draft: creating a draft requires a non-empty body"
            else
                printf '%s\n' "Error: pr_review_draft: no pending review and nothing to create"
            fi
            return 1
        fi
        local create_update_id
        create_update_id=$(printf '%s' "${updates_json}" | jq -r '.[0].comment_id // empty')
        if [[ -n "${create_update_id}" ]]; then
            printf '%s\n' "Error: pr_review_draft: comment_id ${create_update_id} is not in the pending review draft for pull request ${number}; nothing was changed"
            return 1
        fi
        if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
            local create_val create_val_exit=0
            _gh_review_draft_validate_new create_val "${effective_repo}" "${number}" "${new_json}" || create_val_exit=$?
            if [[ ${create_val_exit} -ne 0 ]]; then
                if [[ ${create_val_exit} -eq 2 ]]; then
                    _gh_print_fallback "${args}" && return 0
                    [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_draft: ${create_val}"
                    return 1
                fi
                printf '%s\n' "Error: pr_review_draft: ${create_val}"
                return 1
            fi
        fi

        local threads_part=""
        if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
            local threads_literal
            if ! threads_literal=$(printf '%s' "${new_json}" | jq -r '
                map(
                    "{path: " + (.path | tojson)
                    + ", line: " + (.line | tostring)
                    + ", side: " + (.side // "RIGHT")
                    + ", body: " + (.body | tojson)
                    + (if (.start_line // null) != null
                       then ", startLine: " + (.start_line | tostring) + ", startSide: " + (.start_side // "RIGHT")
                       else "" end)
                    + "}"
                ) | join(", ")' 2>/dev/null); then
                printf '%s\n' "Error: pr_review_draft: could not build the new comment threads"
                return 1
            fi
            threads_part=", threads: [${threads_literal}]"
        fi

        local create_query="mutation(\$pullRequestId: ID!, \$commitOID: GitObjectID, \$body: String!) { addPullRequestReview(input: {pullRequestId: \$pullRequestId, commitOID: \$commitOID, body: \$body${threads_part}}) { pullRequestReview { id fullDatabaseId state } } }"
        log "INFO" "pr_review_draft: create pending review on PR ${number}"
        local create_resp create_exit=0
        _gh_graphql_request create_resp gh api graphql \
            -f "query=${create_query}" \
            -f "pullRequestId=${pr_id}" \
            -f "commitOID=${head_oid}" \
            -f "body=${body}" || create_exit=$?
        if [[ ${create_exit} -ne 0 ]]; then
            if [[ ${create_exit} -eq 2 ]]; then
                _gh_print_fallback "${args}" && return 0
            fi
            [[ "${suppress_errors}" == "true" ]] || \
                printf '%s\n' "Error: pr_review_draft: draft creation failed for pull request ${number}: ${create_resp}; stopped without rollback"
            return 1
        fi
        if ! printf '%s' "${create_resp}" | jq -e '.data.addPullRequestReview.pullRequestReview | type == "object" and (.id | type == "string" and length > 0) and (.fullDatabaseId | type == "string" and length > 0) and (.state == "PENDING")' >/dev/null 2>&1; then
            printf '%s\n' "Error: pr_review_draft: draft creation failed for pull request ${number}: GitHub returned no pending review payload: ${create_resp}; stopped without rollback"
            return 1
        fi
        local created_id
        created_id=$(jq -r '.data.addPullRequestReview.pullRequestReview.fullDatabaseId' <<< "${create_resp}")

        local reread_info reread_info_exit=0 reread_review=""
        _gh_review_draft_fetch_pending reread_info "${effective_repo}" "${number}" || reread_info_exit=$?
        if [[ ${reread_info_exit} -ne 0 ]]; then
            printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${created_id} but verification failed: ${reread_info}"
            return 1
        fi
        reread_review=$(jq -c '.review // null' <<< "${reread_info}")
        if [[ "${reread_review}" == "null" ]]; then
            printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${created_id} but verification failed: no pending review found"
            return 1
        fi
        local reread_comments reread_comments_exit=0
        _gh_review_draft_pending_comments reread_comments "${effective_repo}" "${number}" || reread_comments_exit=$?
        if [[ ${reread_comments_exit} -ne 0 ]]; then
            printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${created_id} but verification failed: ${reread_comments}"
            return 1
        fi
        local reread_final reread_db_id
        if ! reread_final=$(jq -c --argjson comments "${reread_comments}" '. + {comments: $comments}' <<< "${reread_review}" 2>/dev/null); then
            printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${created_id} but verification failed: could not assemble the review object"
            return 1
        fi
        reread_db_id=$(jq -r '.review_id // empty' <<< "${reread_final}")
        if [[ "${reread_db_id}" != "${created_id}" ]]; then
            printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${created_id} but verification failed: re-read returned draft ${reread_db_id:-none}"
            return 1
        fi
        printf '%s\n' "${reread_final}"
        return 0
    fi

    # Existing pending review: gather its comments for preflight and the diff.
    target_review_id=$(jq -r '.review_id // empty' <<< "${target_review}")
    target_node_id=$(jq -r '.id // empty' <<< "${target_review}")
    if [[ -z "${target_review_id}" || -z "${target_node_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: unexpected response from GitHub for the pending review"
        return 1
    fi
    local target_comments target_comments_exit=0
    _gh_review_draft_pending_comments target_comments "${effective_repo}" "${number}" || target_comments_exit=$?
    if [[ ${target_comments_exit} -ne 0 ]]; then
        if [[ ${target_comments_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_draft: ${target_comments}"
            return 1
        fi
        printf '%s\n' "Error: pr_review_draft: ${target_comments}"
        return 1
    fi
    if ! target_review=$(jq -c --argjson comments "${target_comments}" '. + {comments: $comments}' <<< "${target_review}" 2>/dev/null); then
        printf '%s\n' "Error: pr_review_draft: could not assemble the review object"
        return 1
    fi

    local resolved_updates
    if ! resolved_updates=$(jq -c --argjson existing "${target_review}" '
        [.[] | . as $u
         | ([$existing.comments[] | select(.comment_id == $u.comment_id)][0] // null) as $c
         | {comment_id: $u.comment_id, node_id: ($c.id // null), body: $u.body, existing_body: ($c.body // "")}]
    ' <<< "${updates_json}" 2>/dev/null); then
        printf '%s\n' "Error: pr_review_draft: could not match comment ids against the pending review draft"
        return 1
    fi
    local missing_update_id
    missing_update_id=$(printf '%s' "${resolved_updates}" | jq -r '[.[] | select(.node_id == null) | .comment_id][0] // empty')
    if [[ -n "${missing_update_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: comment_id ${missing_update_id} is not in the pending review draft for pull request ${number}; nothing was changed"
        return 1
    fi
    local updates_to_apply
    updates_to_apply=$(printf '%s' "${resolved_updates}" | jq -c '[.[] | select(.body != .existing_body)]')

    if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
        local draft_val draft_val_exit=0
        _gh_review_draft_validate_new draft_val "${effective_repo}" "${number}" "${new_json}" || draft_val_exit=$?
        if [[ ${draft_val_exit} -ne 0 ]]; then
            if [[ ${draft_val_exit} -eq 2 ]]; then
                _gh_print_fallback "${args}" && return 0
                [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_draft: ${draft_val}"
                return 1
            fi
            printf '%s\n' "Error: pr_review_draft: ${draft_val}"
            return 1
        fi
    fi

    local existing_body body_update_needed
    existing_body=$(jq -r '.body // ""' <<< "${target_review}")
    body_update_needed=$(jq -r --arg body "${body}" '(.body // "") != $body' <<< "${target_review}")
    local mutations_needed=false

    if [[ "${body_present}" == "true" && "${body_update_needed}" == "true" ]]; then
        local body_err body_exit=0
        # shellcheck disable=SC2016  # GraphQL variables, not shell vars
        _gh_review_draft_mutate body_err "body update" "${target_review_id}" ".data.updatePullRequestReview.pullRequestReview" "${suppress_errors}" "${args}" \
            gh api graphql \
            -f 'query=mutation($reviewId: ID!, $body: String!) { updatePullRequestReview(input: {pullRequestReviewId: $reviewId, body: $body}) { pullRequestReview { id } } }' \
            -f "reviewId=${target_node_id}" \
            -f "body=${body}" || body_exit=$?
        if [[ ${body_exit} -ne 0 ]]; then
            [[ ${body_exit} -eq 3 ]] && return 0
            [[ -z "${body_err}" ]] || printf '%s\n' "${body_err}"
            return 1
        fi
        mutations_needed=true
    fi

    local update_count update_i=0
    update_count=$(printf '%s' "${updates_to_apply}" | jq 'length')
    while [[ ${update_i} -lt ${update_count} ]]; do
        local update_item update_cid update_node_id update_body update_err update_exit=0
        update_item=$(printf '%s' "${updates_to_apply}" | jq -c ".[${update_i}]")
        update_cid=$(jq -r '.comment_id' <<< "${update_item}")
        update_node_id=$(jq -r '.node_id' <<< "${update_item}")
        update_body=$(jq -ej '.body | . + "x"' <<< "${update_item}")
        update_body=${update_body%x}
        # shellcheck disable=SC2016  # GraphQL variables, not shell vars
        _gh_review_draft_mutate update_err "comment update ${update_cid}" "${target_review_id}" ".data.updatePullRequestReviewComment.pullRequestReviewComment" "${suppress_errors}" "${args}" \
            gh api graphql \
            -f 'query=mutation($id: ID!, $body: String!) { updatePullRequestReviewComment(input: {pullRequestReviewCommentId: $id, body: $body}) { pullRequestReviewComment { id } } }' \
            -f "id=${update_node_id}" \
            -f "body=${update_body}" || update_exit=$?
        if [[ ${update_exit} -ne 0 ]]; then
            [[ ${update_exit} -eq 3 ]] && return 0
            [[ -z "${update_err}" ]] || printf '%s\n' "${update_err}"
            return 1
        fi
        mutations_needed=true
        update_i=$((update_i + 1))
    done

    local new_count new_i=0
    new_count=$(printf '%s' "${new_json}" | jq 'length')
    while [[ ${new_i} -lt ${new_count} ]]; do
        local new_item new_path new_line new_side new_body new_start_line new_start_side
        local thread_err thread_exit=0 thread_query thread_label
        new_item=$(printf '%s' "${new_json}" | jq -c ".[${new_i}]")
        new_path=$(jq -r '.path' <<< "${new_item}")
        new_line=$(jq -r '.line' <<< "${new_item}")
        new_side=$(jq -r '.side' <<< "${new_item}")
        new_body=$(jq -ej '.body | . + "x"' <<< "${new_item}")
        new_body=${new_body%x}
        new_start_line=$(jq -r '.start_line // empty' <<< "${new_item}")
        new_start_side=$(jq -r '.start_side // empty' <<< "${new_item}")
        thread_label="thread creation ${new_path}:${new_line}"
        if [[ -n "${new_start_line}" ]]; then
            # shellcheck disable=SC2016  # GraphQL variables, not shell vars
            thread_query='mutation($reviewId: ID!, $path: String!, $line: Int!, $side: DiffSide!, $body: String!, $startLine: Int!, $startSide: DiffSide!) { addPullRequestReviewThread(input: {pullRequestReviewId: $reviewId, path: $path, line: $line, side: $side, body: $body, startLine: $startLine, startSide: $startSide}) { thread { id } } }'
            _gh_review_draft_mutate thread_err "${thread_label}" "${target_review_id}" ".data.addPullRequestReviewThread.thread" "${suppress_errors}" "${args}" \
                gh api graphql \
                -f "query=${thread_query}" \
                -f "reviewId=${target_node_id}" \
                -f "path=${new_path}" \
                -F "line=${new_line}" \
                -f "side=${new_side}" \
                -f "body=${new_body}" \
                -F "startLine=${new_start_line}" \
                -f "startSide=${new_start_side}" || thread_exit=$?
        else
            # shellcheck disable=SC2016  # GraphQL variables, not shell vars
            thread_query='mutation($reviewId: ID!, $path: String!, $line: Int!, $side: DiffSide!, $body: String!) { addPullRequestReviewThread(input: {pullRequestReviewId: $reviewId, path: $path, line: $line, side: $side, body: $body}) { thread { id } } }'
            _gh_review_draft_mutate thread_err "${thread_label}" "${target_review_id}" ".data.addPullRequestReviewThread.thread" "${suppress_errors}" "${args}" \
                gh api graphql \
                -f "query=${thread_query}" \
                -f "reviewId=${target_node_id}" \
                -f "path=${new_path}" \
                -F "line=${new_line}" \
                -f "side=${new_side}" \
                -f "body=${new_body}" || thread_exit=$?
        fi
        if [[ ${thread_exit} -ne 0 ]]; then
            [[ ${thread_exit} -eq 3 ]] && return 0
            [[ -z "${thread_err}" ]] || printf '%s\n' "${thread_err}"
            return 1
        fi
        mutations_needed=true
        new_i=$((new_i + 1))
    done

    if [[ "${delete_missing}" == "true" ]]; then
        local delete_ids deletes_to_apply delete_count delete_i=0
        delete_ids=$(printf '%s' "${updates_json}" | jq -c '[.[].comment_id]')
        deletes_to_apply=$(printf '%s' "${target_review}" | jq -c --argjson keep "${delete_ids}" '
            [.comments[] | select((.comment_id as $id | $keep | index($id)) == null)]')
        delete_count=$(printf '%s' "${deletes_to_apply}" | jq 'length')
        while [[ ${delete_i} -lt ${delete_count} ]]; do
            local delete_item delete_cid delete_node_id delete_err delete_exit=0
            delete_item=$(printf '%s' "${deletes_to_apply}" | jq -c ".[${delete_i}]")
            delete_cid=$(jq -r '.comment_id' <<< "${delete_item}")
            delete_node_id=$(jq -r '.id // empty' <<< "${delete_item}")
            if [[ -z "${delete_node_id}" ]]; then
                printf '%s\n' "Error: pr_review_draft: comment ${delete_cid} in the pending review draft has no node id; stopped without rollback"
                return 1
            fi
            # shellcheck disable=SC2016  # GraphQL variables, not shell vars
            _gh_review_draft_mutate delete_err "comment deletion ${delete_cid}" "${target_review_id}" ".data.deletePullRequestReviewComment.pullRequestReviewComment" "${suppress_errors}" "${args}" \
                gh api graphql \
                -f 'query=mutation($id: ID!) { deletePullRequestReviewComment(input: {id: $id}) { pullRequestReviewComment { id } } }' \
                -f "id=${delete_node_id}" || delete_exit=$?
            if [[ ${delete_exit} -ne 0 ]]; then
                [[ ${delete_exit} -eq 3 ]] && return 0
                [[ -z "${delete_err}" ]] || printf '%s\n' "${delete_err}"
                return 1
            fi
            mutations_needed=true
            delete_i=$((delete_i + 1))
        done
    fi

    if [[ "${mutations_needed}" != "true" ]]; then
        printf '%s\n' "${target_review}"
        return 0
    fi

    local final_info final_info_exit=0 final_review=""
    _gh_review_draft_fetch_pending final_info "${effective_repo}" "${number}" || final_info_exit=$?
    if [[ ${final_info_exit} -ne 0 ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${target_review_id} but verification failed: ${final_info}"
        return 1
    fi
    final_review=$(jq -c '.review // null' <<< "${final_info}")
    if [[ "${final_review}" == "null" ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${target_review_id} but verification failed: no pending review found"
        return 1
    fi
    local final_comments final_comments_exit=0
    _gh_review_draft_pending_comments final_comments "${effective_repo}" "${number}" || final_comments_exit=$?
    if [[ ${final_comments_exit} -ne 0 ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${target_review_id} but verification failed: ${final_comments}"
        return 1
    fi
    local final_final final_db_id
    if ! final_final=$(jq -c --argjson comments "${final_comments}" '. + {comments: $comments}' <<< "${final_review}" 2>/dev/null); then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${target_review_id} but verification failed: could not assemble the review object"
        return 1
    fi
    final_db_id=$(jq -r '.review_id // empty' <<< "${final_final}")
    if [[ "${final_db_id}" != "${target_review_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${target_review_id} but verification failed: re-read returned draft ${final_db_id:-none}"
        return 1
    fi
    printf '%s\n' "${final_final}"
}

#######################################
# Delete the pending review draft on a pull request.
# The PR-scoped review read verifies the review belongs to the pull request and
# is PENDING before the GraphQL deletePullRequestReview mutation. The mutation
# must return a non-null deleted review payload with the requested node id;
# GitHub's own refusal, including a submitted review's 422, is surfaced.
# Arguments:
#   $1 JSON arguments: number (required), review_id (required), repo /
#      repository / owner+repo, suppress_errors, fallback.
# Outputs:
#   The GraphQL mutation response on stdout, or an error message.
# Returns:
#   0 on success; otherwise 1, or the failed fetch's exit status.
#######################################
tool_pr_review_delete() {
    local args="$1"

    local number review_id repo suppress_errors
    number=$(printf '%s' "${args}" | jq -r '.number // empty')
    review_id=$(printf '%s' "${args}" | jq -r '.review_id // empty')
    repo=$(printf '%s' "${args}" | jq -r '.repo // empty')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')

    if [[ -z "${number}" ]]; then
        printf '%s\n' "Error: number is required for pr_review_delete"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1
    if [[ -z "${review_id}" ]]; then
        printf '%s\n' "Error: review_id is required for pr_review_delete"
        return 1
    fi
    _gh_validate_number "${review_id}" "review_id" || return 1

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local review_out review_err review_exit=0
    _gh_command_output review_out review_err \
        gh api "repos/${effective_repo}/pulls/${number}/reviews/${review_id}" || review_exit=$?
    if [[ ${review_exit} -ne 0 ]]; then
        _gh_print_fallback "${args}" && return 0
        [[ "${suppress_errors}" == "true" ]] || \
            printf '%s\n' "Error: pr_review_delete: reading review ${review_id} on pull request ${number} failed: ${review_out}"
        return "${review_exit}"
    fi
    if ! jq -e 'type == "object"' >/dev/null 2>&1 <<< "${review_out}"; then
        printf '%s\n' "Error: pr_review_delete: unexpected response from GitHub for review ${review_id} on pull request ${number}"
        return 1
    fi
    local state node_id
    state=$(jq -r '.state // ""' <<< "${review_out}" 2>/dev/null) || state=""
    if [[ "${state}" != "PENDING" ]]; then
        printf '%s\n' "Error: pr_review_delete: review ${review_id} on pull request ${number} is not PENDING (state: ${state:-missing}); nothing was deleted"
        return 1
    fi
    node_id=$(jq -r '.node_id // empty' <<< "${review_out}" 2>/dev/null) || node_id=""
    if [[ -z "${node_id}" ]]; then
        printf '%s\n' "Error: pr_review_delete: unexpected response from GitHub for review ${review_id} on pull request ${number}"
        return 1
    fi

    log "INFO" "pr_review_delete: deletePullRequestReview ${node_id}"
    local response delete_exit=0
    # shellcheck disable=SC2016  # GraphQL variables, not shell vars
    _gh_graphql_request response gh api graphql \
        -f 'query=mutation($id: ID!) { deletePullRequestReview(input: {pullRequestReviewId: $id}) { pullRequestReview { id state } } }' \
        -f "id=${node_id}" || delete_exit=$?
    if [[ ${delete_exit} -ne 0 ]]; then
        if [[ ${delete_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
        fi
        [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_delete: deleting review ${review_id} on pull request ${number} failed: ${response}"
        return "${delete_exit}"
    fi
    if ! printf '%s' "${response}" | jq -e '.data.deletePullRequestReview.pullRequestReview | type == "object" and (.id | type == "string" and length > 0)' >/dev/null 2>&1; then
        printf '%s\n' "Error: pr_review_delete: deleting review ${review_id} on pull request ${number} failed: GitHub returned no deleted review payload: ${response}"
        return 1
    fi
    local deleted_id
    deleted_id=$(jq -r '.data.deletePullRequestReview.pullRequestReview.id' <<< "${response}")
    if [[ "${deleted_id}" != "${node_id}" ]]; then
        printf '%s\n' "Error: pr_review_delete: deleting review ${review_id} on pull request ${number} failed: GitHub returned review ${deleted_id}, expected ${node_id}: ${response}"
        return 1
    fi
    printf '%s\n' "${response}"
}
