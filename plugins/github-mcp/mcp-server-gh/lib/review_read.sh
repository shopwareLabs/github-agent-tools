#!/usr/bin/env bash
# Normalized review read tool for gh-tooling MCP server
# Tools: pr_review_view

#######################################
# Read the viewer's pending review from GraphQL. Only the viewer's own pending
# review is visible per pull request; when none exists the helper reports it.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the normalized review JSON or
#      a problem description,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to a normalized review object without comments
#   on success.
# Returns:
#   0 on success; 2 when the GraphQL command failed; 1 when the response carried
#   GraphQL errors, no pending review exists, or the response is malformed.
#######################################
_gh_review_view_pending_review() {
    local __gh_rvp_var="$1" __gh_rvp_repo="$2" __gh_rvp_number="$3"
    local __gh_rvp_owner="${__gh_rvp_repo%%/*}" __gh_rvp_name="${__gh_rvp_repo##*/}"
    local __gh_rvp_resp __gh_rvp_exit=0

    # shellcheck disable=SC2016  # GraphQL variables ($owner and others), not shell vars
    _gh_graphql_request __gh_rvp_resp gh api graphql \
        -f 'query=query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { reviews(states: [PENDING], first: 10) { nodes { id fullDatabaseId state body commit { oid } url author { login } } } } } }' \
        -f "owner=${__gh_rvp_owner}" \
        -f "name=${__gh_rvp_name}" \
        -F "number=${__gh_rvp_number}" || __gh_rvp_exit=$?
    if [[ ${__gh_rvp_exit} -ne 0 ]]; then
        printf -v "${__gh_rvp_var}" '%s' "pending review lookup failed: ${__gh_rvp_resp}"
        return "${__gh_rvp_exit}"
    fi

    local __gh_rvp_nodes __gh_rvp_count
    if ! __gh_rvp_nodes=$(printf '%s' "${__gh_rvp_resp}" | jq -c '
        .data.repository.pullRequest.reviews.nodes
        | if type == "array" then . else error("not an array") end
    ' 2>/dev/null); then
        printf -v "${__gh_rvp_var}" '%s' "unexpected response from GitHub for the pending reviews"
        return 1
    fi
    if ! __gh_rvp_count=$(printf '%s' "${__gh_rvp_nodes}" | jq 'length' 2>/dev/null); then
        printf -v "${__gh_rvp_var}" '%s' "unexpected response from GitHub for the pending reviews"
        return 1
    fi
    if [[ ${__gh_rvp_count} -eq 0 ]]; then
        printf -v "${__gh_rvp_var}" '%s' "no pending review found for pull request ${__gh_rvp_number}"
        return 1
    fi

    local __gh_rvp_review
    if ! __gh_rvp_review=$(printf '%s' "${__gh_rvp_nodes}" | jq -c '.[0]' 2>/dev/null); then
        printf -v "${__gh_rvp_var}" '%s' "unexpected response from GitHub for the pending reviews"
        return 1
    fi
    if ! __gh_rvp_review=$(printf '%s' "${__gh_rvp_review}" | _gh_normalize_graphql_review 2>/dev/null); then
        printf -v "${__gh_rvp_var}" '%s' "unexpected response from GitHub for the pending reviews"
        return 1
    fi
    printf -v "${__gh_rvp_var}" '%s' "${__gh_rvp_review}"
}

#######################################
# Normalize the PENDING comments of the viewer's pending review. Review threads
# carry the diff sides and comment states; only comments in state PENDING
# belong to the pending review. Pagination and its 50-page cap come from the
# shared thread reader.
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
#   0 on success; 2 when a thread page fetch command failed; 1 otherwise.
#######################################
_gh_review_view_pending_comments() {
    local __gh_rvc_var="$1" __gh_rvc_repo="$2" __gh_rvc_number="$3"
    local __gh_rvc_raw __gh_rvc_exit=0

    _gh_threads_fetch_raw __gh_rvc_raw "${__gh_rvc_repo}" "${__gh_rvc_number}" || __gh_rvc_exit=$?
    if [[ ${__gh_rvc_exit} -ne 0 ]]; then
        printf -v "${__gh_rvc_var}" '%s' "pending review comment lookup failed: ${__gh_rvc_raw}"
        return "${__gh_rvc_exit}"
    fi

    local __gh_rvc_result='[]' __gh_rvc_count __gh_rvc_i=0
    if ! __gh_rvc_count=$(printf '%s' "${__gh_rvc_raw}" | jq 'length' 2>/dev/null); then
        printf -v "${__gh_rvc_var}" '%s' "unexpected response from GitHub for the pending review threads"
        return 1
    fi
    while [[ ${__gh_rvc_i} -lt ${__gh_rvc_count} ]]; do
        local __gh_rvc_thread __gh_rvc_normalized
        __gh_rvc_thread=$(printf '%s' "${__gh_rvc_raw}" | jq -c ".[${__gh_rvc_i}]" 2>/dev/null) || {
            printf -v "${__gh_rvc_var}" '%s' "unexpected response from GitHub for the pending review threads"
            return 1
        }
        if ! __gh_rvc_normalized=$(printf '%s' "${__gh_rvc_thread}" | _gh_normalize_graphql_review_thread 2>/dev/null); then
            printf -v "${__gh_rvc_var}" '%s' "unexpected response from GitHub for the pending review threads"
            return 1
        fi
        if ! __gh_rvc_result=$(jq -c --argjson thread "${__gh_rvc_normalized}" \
            '. + ($thread.comments | map(select(.state == "PENDING")))' <<< "${__gh_rvc_result}" 2>/dev/null); then
            printf -v "${__gh_rvc_var}" '%s' "could not collect pending review comments"
            return 1
        fi
        __gh_rvc_i=$((__gh_rvc_i + 1))
    done
    printf -v "${__gh_rvc_var}" '%s' "${__gh_rvc_result}"
}

#######################################
# Read the comments of one submitted review. The PR-wide comments endpoint
# carries the anchors; the review-scoped endpoint returns null anchors, so
# pages of 100 are read from the PR-wide list and filtered by review id. A
# full page at the 50-page cap is an error, never a truncated list.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the normalized comment array
#      or a problem description,
#   $2 repository in owner/repo format,
#   $3 pull request number,
#   $4 review database id as a string.
# Outputs:
#   Nothing on stdout; sets $1 to an array of normalized comments on success.
# Returns:
#   0 on success; 2 when a page fetch failed, 1 on malformed input or when
#   pagination reaches the 50-page cap.
#######################################
_gh_review_view_submitted_comments() {
    local __gh_rvs_var="$1" __gh_rvs_repo="$2" __gh_rvs_number="$3" __gh_rvs_id="$4"
    local __gh_rvs_raw='[]' __gh_rvs_page=1

    while :; do
        local __gh_rvs_page_out __gh_rvs_page_err __gh_rvs_page_exit=0
        _gh_command_output __gh_rvs_page_out __gh_rvs_page_err \
            gh api "repos/${__gh_rvs_repo}/pulls/${__gh_rvs_number}/comments?per_page=100&page=${__gh_rvs_page}" || __gh_rvs_page_exit=$?
        if [[ ${__gh_rvs_page_exit} -ne 0 ]]; then
            printf -v "${__gh_rvs_var}" '%s' "failed to fetch review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}: ${__gh_rvs_page_out}"
            return 2
        fi
        if ! jq -e 'type == "array" and all(.[]; type == "object")' >/dev/null 2>&1 <<< "${__gh_rvs_page_out}"; then
            printf -v "${__gh_rvs_var}" '%s' "malformed review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}"
            return 1
        fi
        if ! __gh_rvs_raw=$(jq -c --arg rid "${__gh_rvs_id}" --argjson page "${__gh_rvs_page_out}" \
            '. + [$page[] | select((.pull_request_review_id | tostring) == $rid)]' <<< "${__gh_rvs_raw}" 2>/dev/null); then
            printf -v "${__gh_rvs_var}" '%s' "could not merge review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}"
            return 1
        fi
        local __gh_rvs_page_count
        if ! __gh_rvs_page_count=$(jq 'length' <<< "${__gh_rvs_page_out}" 2>/dev/null); then
            printf -v "${__gh_rvs_var}" '%s' "malformed review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}"
            return 1
        fi
        [[ ${__gh_rvs_page_count} -lt 100 ]] && break
        if [[ ${__gh_rvs_page} -ge 50 ]]; then
            printf -v "${__gh_rvs_var}" '%s' \
                "review comment pagination for pull request ${__gh_rvs_number} reached the 50-page limit"
            return 1
        fi
        __gh_rvs_page=$((__gh_rvs_page + 1))
    done

    local __gh_rvs_result='[]' __gh_rvs_total __gh_rvs_i=0
    if ! __gh_rvs_total=$(jq 'length' <<< "${__gh_rvs_raw}" 2>/dev/null); then
        printf -v "${__gh_rvs_var}" '%s' "could not read review comments for pull request ${__gh_rvs_number}"
        return 1
    fi
    while [[ ${__gh_rvs_i} -lt ${__gh_rvs_total} ]]; do
        local __gh_rvs_comment __gh_rvs_normalized
        __gh_rvs_comment=$(jq -c ".[${__gh_rvs_i}]" <<< "${__gh_rvs_raw}" 2>/dev/null) || {
            printf -v "${__gh_rvs_var}" '%s' "could not read review comment ${__gh_rvs_i} for pull request ${__gh_rvs_number}"
            return 1
        }
        if ! __gh_rvs_normalized=$(printf '%s' "${__gh_rvs_comment}" | _gh_normalize_rest_review_comment 2>/dev/null); then
            printf -v "${__gh_rvs_var}" '%s' \
                "unexpected response from GitHub for review comment ${__gh_rvs_i} on pull request ${__gh_rvs_number}"
            return 1
        fi
        if ! __gh_rvs_result=$(jq -c --argjson comment "${__gh_rvs_normalized}" \
            '. + [$comment]' <<< "${__gh_rvs_result}" 2>/dev/null); then
            printf -v "${__gh_rvs_var}" '%s' "could not normalize review comment ${__gh_rvs_i} on pull request ${__gh_rvs_number}"
            return 1
        fi
        __gh_rvs_i=$((__gh_rvs_i + 1))
    done
    printf -v "${__gh_rvs_var}" '%s' "${__gh_rvs_result}"
}

#######################################
# Get one normalized pull request review with its inline comments.
# Without review_id the viewer's pending review is read from GraphQL and fails
# when none exists. With review_id the review is read through the PR-scoped
# REST review endpoint to verify it belongs to the pull request: PENDING
# reviews read comments through GraphQL reviewThreads filtered to state
# PENDING, submitted reviews read paginated PR-wide comments filtered by
# pull_request_review_id. Thread replies belong to pr_threads.
# Arguments:
#   $1 JSON arguments: number (required), review_id (optional), repo /
#      repository / owner+repo, jq_filter, max_lines, suppress_errors, fallback.
# Outputs:
#   The normalized review object (after optional jq_filter/max_lines) on stdout.
# Returns:
#   0 on success; otherwise 1, or 2 when a fetch command failed.
#######################################
tool_pr_review_view() {
    local args="$1"

    local number review_id jq_filter suppress_errors max_lines
    number=$(echo "${args}" | jq -r '.number // empty')
    review_id=$(echo "${args}" | jq -r '.review_id // empty')
    jq_filter=$(echo "${args}" | jq -r '.jq_filter // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    max_lines=$(echo "${args}" | jq -r '.max_lines // empty')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for pr_review_view"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1
    if [[ -n "${review_id}" ]]; then
        _gh_validate_number "${review_id}" "review_id" || return 1
    fi
    _gh_validate_jq_filter "${jq_filter}" || return 1

    _gh_resolve_owner_repo_optional "${args}" || return 1
    local effective_repo=""
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local review_json state
    if [[ -n "${review_id}" ]]; then
        local review_out review_err review_exit=0
        _gh_command_output review_out review_err \
            gh api "repos/${effective_repo}/pulls/${number}/reviews/${review_id}" || review_exit=$?
        if [[ ${review_exit} -ne 0 ]]; then
            _gh_print_fallback "${args}" && return 0
            [[ "${suppress_errors}" == "true" ]] || \
                printf '%s\n' "Error: pr_review_view: reading review ${review_id} on pull request ${number} failed: ${review_out}"
            return "${review_exit}"
        fi
        if ! jq -e 'type == "object"' >/dev/null 2>&1 <<< "${review_out}"; then
            printf '%s\n' "Error: pr_review_view: unexpected response from GitHub for review ${review_id} on pull request ${number}"
            return 1
        fi
        if ! state=$(jq -r '.state // ""' <<< "${review_out}" 2>/dev/null); then
            printf '%s\n' "Error: pr_review_view: unexpected response from GitHub for review ${review_id} on pull request ${number}"
            return 1
        fi
        if ! review_json=$(printf '%s' "${review_out}" | _gh_normalize_rest_review 2>/dev/null); then
            printf '%s\n' "Error: pr_review_view: unexpected response from GitHub for review ${review_id} on pull request ${number}"
            return 1
        fi
    else
        local pending_exit=0
        _gh_review_view_pending_review review_json "${effective_repo}" "${number}" || pending_exit=$?
        if [[ ${pending_exit} -ne 0 ]]; then
            if [[ ${pending_exit} -eq 2 ]]; then
                _gh_print_fallback "${args}" && return 0
                [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_view: ${review_json}"
                return 1
            fi
            printf '%s\n' "Error: pr_review_view: ${review_json}"
            return 1
        fi
        state="PENDING"
    fi

    local comments
    if [[ "${state}" == "PENDING" ]]; then
        local comments_exit=0
        _gh_review_view_pending_comments comments "${effective_repo}" "${number}" || comments_exit=$?
        if [[ ${comments_exit} -ne 0 ]]; then
            if [[ ${comments_exit} -eq 2 ]]; then
                _gh_print_fallback "${args}" && return 0
                [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_view: ${comments}"
                return 1
            fi
            printf '%s\n' "Error: pr_review_view: ${comments}"
            return 1
        fi
    else
        local comments_exit=0
        _gh_review_view_submitted_comments comments "${effective_repo}" "${number}" "${review_id}" || comments_exit=$?
        if [[ ${comments_exit} -ne 0 ]]; then
            if [[ ${comments_exit} -eq 2 ]]; then
                _gh_print_fallback "${args}" && return 0
                [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "Error: pr_review_view: ${comments}"
                return 1
            fi
            printf '%s\n' "Error: pr_review_view: ${comments}"
            return 1
        fi
    fi

    local result
    if ! result=$(jq -c --argjson comments "${comments}" '. + {comments: $comments}' <<< "${review_json}" 2>/dev/null); then
        printf '%s\n' "Error: pr_review_view: could not assemble the review object"
        return 1
    fi
    _gh_post_process "${result}" "${jq_filter}" "" 0 0 false false "${max_lines}" "" || return $?
}
