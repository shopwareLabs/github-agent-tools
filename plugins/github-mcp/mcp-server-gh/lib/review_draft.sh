#!/usr/bin/env bash
# PR review draft write tools and helpers for gh-tooling MCP server
# Tools: pr_review_draft, pr_review_delete


#######################################
# Validate new draft comment anchors against the commit the draft targets,
# using the shared anchor helper. A target commit other than the PR head
# cannot be validated from the files endpoint and refuses as unknown. The
# report keeps one result per comment; any invalid or unknown result refuses
# the write with that report.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives an error message,
#   $2 repository in owner/repo format,
#   $3 pull request number,
#   $4 new comments as a JSON array,
#   $5 target commit SHA the draft is anchored to.
# Outputs:
#   Nothing on stdout; sets $1 to an error message on failure.
# Returns:
#   0 when every anchor is valid; 2 when the PR head or files fetch command
#   failed; 1 when the target commit is missing, the input or a response is
#   malformed, or any anchor is invalid or unknown.
#######################################
_gh_review_draft_validate_new() {
    local __gh_rdv_var="$1" __gh_rdv_repo="$2" __gh_rdv_number="$3" __gh_rdv_comments="$4" __gh_rdv_target="$5"
    local __gh_rdv_fetch __gh_rdv_exit=0

    if [[ -z "${__gh_rdv_target}" ]]; then
        printf -v "${__gh_rdv_var}" '%s' "the pending review commit is unknown; new anchors cannot be validated; nothing was written"
        return 1
    fi
    _gh_pr_anchor_fetch __gh_rdv_fetch "${__gh_rdv_repo}" "${__gh_rdv_number}" "${__gh_rdv_target}" || __gh_rdv_exit=$?
    if [[ ${__gh_rdv_exit} -ne 0 ]]; then
        printf -v "${__gh_rdv_var}" '%s' "${__gh_rdv_fetch}"
        return "${__gh_rdv_exit}"
    fi

    local __gh_rdv_head __gh_rdv_pages
    __gh_rdv_head=$(printf '%s' "${__gh_rdv_fetch}" | jq -r '.head_sha // empty')
    __gh_rdv_pages=$(printf '%s' "${__gh_rdv_fetch}" | jq -c '.files_pages // empty')

    local __gh_rdv_comments_with_commit __gh_rdv_report
    __gh_rdv_comments_with_commit=$(printf '%s' "${__gh_rdv_comments}" | jq -c --arg commit "${__gh_rdv_target}" '[.[] + {commit_id: $commit}]')
    if ! _gh_pr_anchor_validate __gh_rdv_report "${__gh_rdv_head}" "${__gh_rdv_pages}" "${__gh_rdv_comments_with_commit}"; then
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
# payload is a failure. Failures print the error naming the operation and draft
# id unless suppress_errors hides a gh failure; a gh command failure answered
# by fallback returns 2.
# Globals:
#   none
# Arguments:
#   $1 operation label,
#   $2 draft review database id,
#   $3 jq expression for the payload object,
#   $4 suppress_errors flag (true or false),
#   $5 the tool arguments JSON, for fallback,
#   $6... the gh command and its arguments.
# Outputs:
#   Nothing on stdout, or an error message on failure.
# Returns:
#   0 on success; 2 when a gh command failure was answered by fallback;
#   1 on any other failure.
#######################################
_gh_review_draft_mutate() {
    local __gh_rdm_op="$1" __gh_rdm_draft="$2" __gh_rdm_payload="$3"
    local __gh_rdm_suppress="$4" __gh_rdm_args="$5"
    shift 5
    local __gh_rdm_resp __gh_rdm_exit=0

    _gh_graphql_request __gh_rdm_resp "$@" || __gh_rdm_exit=$?
    if [[ ${__gh_rdm_exit} -ne 0 ]]; then
        if [[ ${__gh_rdm_exit} -eq 2 ]] && _gh_print_fallback "${__gh_rdm_args}"; then
            return 2
        fi
        if [[ "${__gh_rdm_suppress}" != "true" ]]; then
            printf '%s\n' "Error: pr_review_draft: ${__gh_rdm_op} failed for draft ${__gh_rdm_draft}: ${__gh_rdm_resp}; stopped without rollback"
        fi
        return 1
    fi
    if ! printf '%s' "${__gh_rdm_resp}" | jq -e "${__gh_rdm_payload} | type == \"object\" and (.id | type == \"string\" and length > 0)" >/dev/null 2>&1; then
        printf '%s\n' "Error: pr_review_draft: ${__gh_rdm_op} failed for draft ${__gh_rdm_draft}: GitHub returned no valid payload: ${__gh_rdm_resp}; stopped without rollback"
        return 1
    fi
}

#######################################
# Re-read the pending review after mutations and return it with its comments.
# A failed or mismatched re-read prints the applied-but-unverified error naming
# the draft and returns 1.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the normalized draft JSON,
#   $2 repository in owner/repo format,
#   $3 pull request number,
#   $4 expected draft review database id.
# Outputs:
#   Nothing on stdout; sets $1 on success, otherwise prints an error.
# Returns:
#   0 on success; 1 on fetch, comment, or id mismatch failure.
#######################################
_gh_review_draft_reread() {
    local __gh_rdr_var="$1" __gh_rdr_repo="$2" __gh_rdr_number="$3" __gh_rdr_id="$4"
    local __gh_rdr_info __gh_rdr_exit=0

    _gh_pending_review_fetch __gh_rdr_info "${__gh_rdr_repo}" "${__gh_rdr_number}" || __gh_rdr_exit=$?
    if [[ ${__gh_rdr_exit} -ne 0 ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${__gh_rdr_id} but verification failed: ${__gh_rdr_info}"
        return 1
    fi
    local __gh_rdr_review
    __gh_rdr_review=$(jq -c '.review // null' <<< "${__gh_rdr_info}")
    if [[ "${__gh_rdr_review}" == "null" ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${__gh_rdr_id} but verification failed: no pending review found"
        return 1
    fi
    local __gh_rdr_comments __gh_rdr_comments_exit=0
    _gh_threads_pending_comments __gh_rdr_comments "${__gh_rdr_repo}" "${__gh_rdr_number}" || __gh_rdr_comments_exit=$?
    if [[ ${__gh_rdr_comments_exit} -ne 0 ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${__gh_rdr_id} but verification failed: ${__gh_rdr_comments}"
        return 1
    fi
    local __gh_rdr_final __gh_rdr_db_id
    __gh_rdr_final=$(jq -c --argjson comments "${__gh_rdr_comments}" '. + {comments: $comments}' <<< "${__gh_rdr_review}")
    __gh_rdr_db_id=$(jq -r '.review_id // empty' <<< "${__gh_rdr_final}")
    if [[ "${__gh_rdr_db_id}" != "${__gh_rdr_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: writes were applied to draft ${__gh_rdr_id} but verification failed: re-read returned draft ${__gh_rdr_db_id:-none}"
        return 1
    fi
    printf -v "${__gh_rdr_var}" '%s' "${__gh_rdr_final}"
}

#######################################
# Create or update the pending review draft on a pull request.
# Without an existing draft, a non-empty body creates one with all new comment
# threads in a single addPullRequestReview mutation. With an existing draft,
# mutations run in this order: body update, existing comment updates, new
# threads, deletions of comments missing from the input when delete_missing is
# true. Preflight validates the draft ownership, pending state, comment ids,
# input shapes, and new anchors against the commit the draft targets before the
# first mutation. After mutations the normalized draft is re-read once and
# returned; a failed re-read reports the draft id and that writes were applied.
# Arguments:
#   $1 JSON arguments: number (required), review_id, body, comments,
#      delete_missing, repo, suppress_errors, fallback.
# Outputs:
#   The normalized draft review JSON on stdout, or an error message.
# Returns:
#   0 on success; otherwise 1.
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

    if ! comments_json=$(printf '%s' "${args}" | jq -ce '
        (if has("comments") and .comments != null then .comments else [] end)
        | if type != "array" then error("not an array")
          elif all(.[]; (.body // "") != "" and (if has("comment_id") then ((.comment_id | tostring) != "") else true end)) then .
          else error("empty comment field") end
    ' 2>/dev/null); then
        printf '%s\n' "Error: pr_review_draft: comments must be an array of objects with a non-empty body"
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
    local updates_json new_json
    updates_json=$(printf '%s' "${comments_json}" | jq -c '
        [.[] | select(has("comment_id")) | {comment_id: (.comment_id | tostring), body: .body}]')
    new_json=$(printf '%s' "${comments_json}" | jq -c '
        [.[] | select(has("comment_id") | not)
         | {path: .path, line: .line, side: (.side // "RIGHT"), body: .body,
            start_line: (.start_line // null), start_side: (.start_side // null)}]')
    if ! _gh_pr_anchor_items_valid "${new_json}"; then
        printf '%s\n' "Error: pr_review_draft: each new comment requires a non-empty path"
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


    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local target_review="null" target_review_id="" target_node_id="" pr_id="" head_oid=""

    local info info_exit=0
    _gh_pending_review_fetch info "${effective_repo}" "${number}" || info_exit=$?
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
            printf '%s\n' "Error: pr_review_draft: review ${review_id} is not the pending review of pull request ${number} (missing, not PENDING, or not yours); nothing was changed"
            return 1
        fi
    fi

    # No pending review: apply the create rows of the draft state table.
    if [[ "${target_review}" == "null" ]]; then
        if [[ -z "${body}" ]]; then
            # shellcheck disable=SC2312  # the JSON was produced by jq above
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
        # shellcheck disable=SC2312  # the JSON was produced by jq above
        if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
            local create_val create_val_exit=0
            _gh_review_draft_validate_new create_val "${effective_repo}" "${number}" "${new_json}" "${head_oid}" || create_val_exit=$?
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
        # shellcheck disable=SC2312  # the JSON was produced by jq above
        if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
            local threads_literal
            threads_literal=$(printf '%s' "${new_json}" | jq -r '
                map(
                    "{path: " + (.path | tojson)
                    + ", line: " + (.line | tostring)
                    + ", side: " + .side
                    + ", body: " + (.body | tojson)
                    + (if (.start_line // null) != null
                       then ", startLine: " + (.start_line | tostring) + ", startSide: " + .start_side
                       else "" end)
                    + "}"
                ) | join(", ")')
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

        local reread_final
        _gh_review_draft_reread reread_final "${effective_repo}" "${number}" "${created_id}" || return 1
        printf '%s\n' "${reread_final}"
        return 0
    fi

    # Existing pending review: gather its comments for preflight and the diff.
    target_review_id=$(jq -r '.review_id // empty' <<< "${target_review}")
    target_node_id=$(jq -r '.id // empty' <<< "${target_review}")
    local target_comments target_comments_exit=0
    _gh_threads_pending_comments target_comments "${effective_repo}" "${number}" || target_comments_exit=$?
    if [[ ${target_comments_exit} -ne 0 ]]; then
        if [[ ${target_comments_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_draft: ${target_comments}"
            return 1
        fi
        printf '%s\n' "Error: pr_review_draft: ${target_comments}"
        return 1
    fi
    target_review=$(jq -c --argjson comments "${target_comments}" '. + {comments: $comments}' <<< "${target_review}")

    local resolved_updates
    resolved_updates=$(jq -c --argjson existing "${target_review}" '
        [.[] | . as $u
         | ([$existing.comments[] | select(.comment_id == $u.comment_id)][0] // null) as $c
         | {comment_id: $u.comment_id, node_id: ($c.id // null), body: $u.body, existing_body: ($c.body // "")}]
    ' <<< "${updates_json}")
    local missing_update_id
    missing_update_id=$(printf '%s' "${resolved_updates}" | jq -r '[.[] | select(.node_id == null) | .comment_id][0] // empty')
    if [[ -n "${missing_update_id}" ]]; then
        printf '%s\n' "Error: pr_review_draft: comment_id ${missing_update_id} is not in the pending review draft for pull request ${number}; nothing was changed"
        return 1
    fi
    local updates_to_apply
    updates_to_apply=$(printf '%s' "${resolved_updates}" | jq -c '[.[] | select(.body != .existing_body)]')

    # shellcheck disable=SC2312  # the JSON was produced by jq above
    if [[ $(printf '%s' "${new_json}" | jq 'length') -gt 0 ]]; then
        local draft_val draft_val_exit=0 draft_commit
        draft_commit=$(jq -r '.commit_id // empty' <<< "${target_review}")
        _gh_review_draft_validate_new draft_val "${effective_repo}" "${number}" "${new_json}" "${draft_commit}" || draft_val_exit=$?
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

    local body_update_needed
    body_update_needed=$(jq -r --arg body "${body}" '(.body // "") != $body' <<< "${target_review}")
    local mutations_needed=false

    if [[ "${body_present}" == "true" && "${body_update_needed}" == "true" ]]; then
        local body_exit=0
        # shellcheck disable=SC2016  # GraphQL variables, not shell vars
        _gh_review_draft_mutate "body update" "${target_review_id}" ".data.updatePullRequestReview.pullRequestReview" "${suppress_errors}" "${args}" \
            gh api graphql \
            -f 'query=mutation($reviewId: ID!, $body: String!) { updatePullRequestReview(input: {pullRequestReviewId: $reviewId, body: $body}) { pullRequestReview { id } } }' \
            -f "reviewId=${target_node_id}" \
            -f "body=${body}" || body_exit=$?
        [[ ${body_exit} -eq 0 ]] || { [[ ${body_exit} -eq 2 ]] && return 0; return 1; }
        mutations_needed=true
    fi

    local update_count update_i=0
    update_count=$(printf '%s' "${updates_to_apply}" | jq 'length')
    while [[ ${update_i} -lt ${update_count} ]]; do
        local update_item update_cid update_node_id update_body update_exit=0
        update_item=$(printf '%s' "${updates_to_apply}" | jq -c ".[${update_i}]")
        update_cid=$(jq -r '.comment_id' <<< "${update_item}")
        update_node_id=$(jq -r '.node_id' <<< "${update_item}")
        update_body=$(jq -ej '.body | . + "x"' <<< "${update_item}")
        update_body=${update_body%x}
        # shellcheck disable=SC2016  # GraphQL variables, not shell vars
        _gh_review_draft_mutate "comment update ${update_cid}" "${target_review_id}" ".data.updatePullRequestReviewComment.pullRequestReviewComment" "${suppress_errors}" "${args}" \
            gh api graphql \
            -f 'query=mutation($id: ID!, $body: String!) { updatePullRequestReviewComment(input: {pullRequestReviewCommentId: $id, body: $body}) { pullRequestReviewComment { id } } }' \
            -f "id=${update_node_id}" \
            -f "body=${update_body}" || update_exit=$?
        [[ ${update_exit} -eq 0 ]] || { [[ ${update_exit} -eq 2 ]] && return 0; return 1; }
        mutations_needed=true
        update_i=$((update_i + 1))
    done

    local new_count new_i=0
    new_count=$(printf '%s' "${new_json}" | jq 'length')
    while [[ ${new_i} -lt ${new_count} ]]; do
        local new_item new_path new_line new_side new_body new_start_line new_start_side
        local thread_exit=0 thread_query thread_label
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
            _gh_review_draft_mutate "${thread_label}" "${target_review_id}" ".data.addPullRequestReviewThread.thread" "${suppress_errors}" "${args}" \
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
            _gh_review_draft_mutate "${thread_label}" "${target_review_id}" ".data.addPullRequestReviewThread.thread" "${suppress_errors}" "${args}" \
                gh api graphql \
                -f "query=${thread_query}" \
                -f "reviewId=${target_node_id}" \
                -f "path=${new_path}" \
                -F "line=${new_line}" \
                -f "side=${new_side}" \
                -f "body=${new_body}" || thread_exit=$?
        fi
        [[ ${thread_exit} -eq 0 ]] || { [[ ${thread_exit} -eq 2 ]] && return 0; return 1; }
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
            local delete_item delete_cid delete_node_id delete_exit=0
            delete_item=$(printf '%s' "${deletes_to_apply}" | jq -c ".[${delete_i}]")
            delete_cid=$(jq -r '.comment_id' <<< "${delete_item}")
            delete_node_id=$(jq -r '.id // empty' <<< "${delete_item}")
            # shellcheck disable=SC2016  # GraphQL variables, not shell vars
            _gh_review_draft_mutate "comment deletion ${delete_cid}" "${target_review_id}" ".data.deletePullRequestReviewComment.pullRequestReviewComment" "${suppress_errors}" "${args}" \
                gh api graphql \
                -f 'query=mutation($id: ID!) { deletePullRequestReviewComment(input: {id: $id}) { pullRequestReviewComment { id } } }' \
                -f "id=${delete_node_id}" || delete_exit=$?
            [[ ${delete_exit} -eq 0 ]] || { [[ ${delete_exit} -eq 2 ]] && return 0; return 1; }
            mutations_needed=true
            delete_i=$((delete_i + 1))
        done
    fi

    if [[ "${mutations_needed}" != "true" ]]; then
        printf '%s\n' "${target_review}"
        return 0
    fi

    local final_review
    _gh_review_draft_reread final_review "${effective_repo}" "${number}" "${target_review_id}" || return 1
    printf '%s\n' "${final_review}"
}

#######################################
# Delete the pending review draft on a pull request.
# The PR-scoped review read verifies the review belongs to the pull request and
# is PENDING before the GraphQL deletePullRequestReview mutation. The mutation
# must return a non-null deleted review payload with the requested node id;
# GitHub's own refusal, including a submitted review's 422, is surfaced.
# Arguments:
#   $1 JSON arguments: number (required), review_id (required), repo,
#      suppress_errors, fallback.
# Outputs:
#   The GraphQL mutation response on stdout, or an error message.
# Returns:
#   0 on success; otherwise the failed review lookup's exit status, 2 when
#   the delete mutation command failed, or 1 otherwise.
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

    local review_out review_exit=0
    _gh_command_output review_out \
        gh api "repos/${effective_repo}/pulls/${number}/reviews/${review_id}" || review_exit=$?
    if [[ ${review_exit} -ne 0 ]]; then
        _gh_print_fallback "${args}" && return 0
        [[ "${suppress_errors}" == "true" ]] || \
            printf '%s\n' "Error: pr_review_delete: reading review ${review_id} on pull request ${number} failed: ${review_out}"
        return "${review_exit}"
    fi
    local state node_id
    state=$(jq -r '.state // ""' <<< "${review_out}" 2>/dev/null) || state=""
    if [[ "${state}" != "PENDING" ]]; then
        printf '%s\n' "Error: pr_review_delete: review ${review_id} on pull request ${number} is not PENDING (state: ${state:-missing}); nothing was deleted"
        return 1
    fi
    node_id=$(jq -r '.node_id // empty' <<< "${review_out}" 2>/dev/null) || node_id=""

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
