#!/usr/bin/env bash
# Normalized review read tool for gh-tooling MCP server
# Tools: pr_review_view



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
        local __gh_rvs_page_out __gh_rvs_page_exit=0
        _gh_command_output __gh_rvs_page_out \
            gh api "repos/${__gh_rvs_repo}/pulls/${__gh_rvs_number}/comments?per_page=100&page=${__gh_rvs_page}" || __gh_rvs_page_exit=$?
        if [[ ${__gh_rvs_page_exit} -ne 0 ]]; then
            printf -v "${__gh_rvs_var}" '%s' "failed to fetch review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}: ${__gh_rvs_page_out}"
            return 2
        fi
        if ! jq -e 'type == "array" and all(.[]; type == "object")' >/dev/null 2>&1 <<< "${__gh_rvs_page_out}"; then
            printf -v "${__gh_rvs_var}" '%s' "malformed review comments page ${__gh_rvs_page} for pull request ${__gh_rvs_number}"
            return 1
        fi
        __gh_rvs_raw=$(jq -cs --arg rid "${__gh_rvs_id}" \
            '.[0] + [.[1][] | select((.pull_request_review_id | tostring) == $rid)]' \
            <<< "${__gh_rvs_raw}"$'\n'"${__gh_rvs_page_out}")
        local __gh_rvs_page_count
        __gh_rvs_page_count=$(jq 'length' <<< "${__gh_rvs_page_out}")
        [[ ${__gh_rvs_page_count} -lt 100 ]] && break
        if [[ ${__gh_rvs_page} -ge 50 ]]; then
            printf -v "${__gh_rvs_var}" '%s' \
                "review comment pagination for pull request ${__gh_rvs_number} reached the 50-page limit"
            return 1
        fi
        __gh_rvs_page=$((__gh_rvs_page + 1))
    done

    local __gh_rvs_result
    if ! _gh_normalize_array __gh_rvs_result "${__gh_rvs_raw}" _gh_normalize_rest_review_comment; then
        printf -v "${__gh_rvs_var}" '%s' \
            "unexpected response from GitHub for review comment ${__gh_rvs_result} on pull request ${__gh_rvs_number}"
        return 1
    fi
    printf -v "${__gh_rvs_var}" '%s' "${__gh_rvs_result}"
}

#######################################
# Report a failed step of a review read tool. A failed gh command answered by
# fallback returns 0 so the caller can return success; otherwise prints the
# error unless suppress_errors hides it and returns 1.
# Globals:
#   none
# Arguments:
#   $1 tool name, for the error message,
#   $2 exit status of the failed step,
#   $3 error message,
#   $4 the tool arguments JSON, for fallback,
#   $5 suppress_errors flag.
# Outputs:
#   The error message on stdout, or the fallback text.
# Returns:
#   0 when fallback answered; 1 otherwise.
#######################################
_gh_review_view_report_failure() {
    local __gh_rvr_tool="$1" __gh_rvr_exit="$2" __gh_rvr_message="$3" __gh_rvr_args="$4" __gh_rvr_suppress="$5"

    if [[ ${__gh_rvr_exit} -eq 2 ]] && _gh_print_fallback "${__gh_rvr_args}"; then
        return 0
    fi
    if [[ ${__gh_rvr_exit} -ne 2 || "${__gh_rvr_suppress}" != "true" ]]; then
        printf '%s\n' "Error: ${__gh_rvr_tool}: ${__gh_rvr_message}"
    fi
    return 1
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
#   0 on success; otherwise the failed REST review lookup's exit status, or 1
#   for any other failure.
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
    # shellcheck disable=SC2154  # _GH_OWNER and _GH_REPO are set by _gh_resolve_owner_repo_optional
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local review_json state
    if [[ -n "${review_id}" ]]; then
        local review_out review_exit=0
        _gh_command_output review_out \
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
        state=$(jq -r '.state // ""' <<< "${review_out}")
        if ! review_json=$(printf '%s' "${review_out}" | _gh_normalize_rest_review 2>/dev/null); then
            printf '%s\n' "Error: pr_review_view: unexpected response from GitHub for review ${review_id} on pull request ${number}"
            return 1
        fi
    else
        local pending_lookup pending_exit=0
        _gh_pending_review_fetch pending_lookup "${effective_repo}" "${number}" || pending_exit=$?
        if [[ ${pending_exit} -ne 0 ]]; then
            _gh_review_view_report_failure pr_review_view "${pending_exit}" "${pending_lookup}" "${args}" "${suppress_errors}"
            return $?
        fi
        review_json=$(jq -c '.review // null' <<< "${pending_lookup}")
        if [[ "${review_json}" == "null" ]]; then
            printf '%s\n' "Error: pr_review_view: no pending review found for pull request ${number}"
            return 1
        fi
        state="PENDING"
    fi

    local comments comments_exit=0
    if [[ "${state}" == "PENDING" ]]; then
        _gh_threads_pending_comments comments "${effective_repo}" "${number}" || comments_exit=$?
    else
        _gh_review_view_submitted_comments comments "${effective_repo}" "${number}" "${review_id}" || comments_exit=$?
    fi
    if [[ ${comments_exit} -ne 0 ]]; then
        _gh_review_view_report_failure pr_review_view "${comments_exit}" "${comments}" "${args}" "${suppress_errors}"
        return $?
    fi

    local result
    result=$(jq -cs '.[0] + {comments: .[1]}' <<< "${review_json}"$'\n'"${comments}")
    _gh_post_process "${result}" "${jq_filter}" "" 0 0 false false "${max_lines}" "" || return $?
}
