#!/usr/bin/env bash
# Pull request snapshot read tool for gh-tooling MCP server
# Tools: pr_review_snapshot
# Uses the thread reader of threads.sh and the failure report of review_read.sh.


#######################################
# Read every page of a REST list endpoint, 100 items per page, and merge the
# pages into one array.
# Arguments:
#   $1 name of the caller's variable that receives the array or a problem
#      description,
#   $2 endpoint without a query string,
#   $3 what is listed, for the problem description,
#   $4 page limit of an endpoint that GitHub cuts off (optional). More pages,
#      or a full last page at the limit, leave completeness unproven.
# Outputs:
#   Nothing on stdout; sets $1.
# Returns:
#   0 on success; 2 when the gh command failed; 1 on a malformed response or
#   when the page limit is reached.
#######################################
_gh_review_snapshot_list() {
    local __gh_rsl_var="$1" __gh_rsl_endpoint="$2" __gh_rsl_label="$3" __gh_rsl_limit="${4:-}"
    local __gh_rsl_pages

    if ! _gh_command_output __gh_rsl_pages \
        gh api "${__gh_rsl_endpoint}?per_page=100" --paginate --slurp; then
        printf -v "${__gh_rsl_var}" '%s' "failed to fetch ${__gh_rsl_label}: ${__gh_rsl_pages}"
        return 2
    fi
    if ! jq -e 'type == "array" and all(.[]; type == "array" and all(.[]; type == "object"))' \
        >/dev/null 2>&1 <<< "${__gh_rsl_pages}"; then
        printf -v "${__gh_rsl_var}" '%s' "unexpected response from GitHub for ${__gh_rsl_label}"
        return 1
    fi
    if [[ -n "${__gh_rsl_limit}" ]] && jq -e --argjson limit "${__gh_rsl_limit}" \
        'length > $limit or (length == $limit and (.[-1] | length) == 100)' >/dev/null <<< "${__gh_rsl_pages}"; then
        printf -v "${__gh_rsl_var}" '%s' \
            "${__gh_rsl_label} reached the ${__gh_rsl_limit}-page limit, so the list cannot be proven complete; leave it out of sections"
        return 1
    fi
    local __gh_rsl_merged
    if ! __gh_rsl_merged=$(jq -c 'add // []' <<< "${__gh_rsl_pages}"); then
        printf -v "${__gh_rsl_var}" '%s' "unexpected response from GitHub for ${__gh_rsl_label}"
        return 1
    fi
    printf -v "${__gh_rsl_var}" '%s' "${__gh_rsl_merged}"
}

#######################################
# Fetch one section of a pull request snapshot.
# Arguments:
#   $1 name of the caller's variable that receives the section JSON or a
#      problem description,
#   $2 section name, one of the values tool_pr_review_snapshot accepts,
#   $3 repository in owner/repo format,
#   $4 pull request number.
# Outputs:
#   Nothing on stdout; sets $1.
# Returns:
#   0 on success; 2 when a gh command failed; 1 on a malformed response, a
#   GraphQL error, or a list limit.
#######################################
_gh_review_snapshot_section() {
    local __gh_rss_var="$1" __gh_rss_section="$2" __gh_rss_repo="$3" __gh_rss_number="$4"
    local __gh_rss_pull="repos/${__gh_rss_repo}/pulls/${__gh_rss_number}"
    local __gh_rss_of="of pull request ${__gh_rss_number}"
    local __gh_rss_raw __gh_rss_result __gh_rss_exit=0

    case "${__gh_rss_section}" in
        pull_request)
            _gh_command_output __gh_rss_result \
                gh pr view "${__gh_rss_number}" --repo "${__gh_rss_repo}" \
                --json number,title,body,state,author,baseRefName,headRefName,headRefOid,url,isDraft,mergeable,labels,reviewDecision,additions,deletions,changedFiles,createdAt,updatedAt,closedAt,mergedAt \
                || __gh_rss_exit=2
            if [[ ${__gh_rss_exit} -ne 0 ]]; then
                __gh_rss_result="failed to fetch pull request ${__gh_rss_number}: ${__gh_rss_result}"
            elif ! jq -e 'type == "object"' >/dev/null 2>&1 <<< "${__gh_rss_result}"; then
                __gh_rss_result="unexpected response from GitHub for pull request ${__gh_rss_number}"
                __gh_rss_exit=1
            fi
            ;;
        issue_comments)
            _gh_review_snapshot_list __gh_rss_result \
                "repos/${__gh_rss_repo}/issues/${__gh_rss_number}/comments" \
                "conversation comments ${__gh_rss_of}" || __gh_rss_exit=$?
            ;;
        reviews)
            _gh_review_snapshot_list __gh_rss_raw "${__gh_rss_pull}/reviews" \
                "reviews ${__gh_rss_of}" || __gh_rss_exit=$?
            if [[ ${__gh_rss_exit} -ne 0 ]]; then
                __gh_rss_result="${__gh_rss_raw}"
            else
                local __gh_rss_filtered
                if ! __gh_rss_filtered=$(jq -c '[.[] | select(.state != "PENDING")]' <<< "${__gh_rss_raw}"); then
                    __gh_rss_result="unexpected response from GitHub for reviews ${__gh_rss_of}"
                    __gh_rss_exit=1
                elif ! _gh_normalize_array __gh_rss_result "${__gh_rss_filtered}" _gh_normalize_rest_review; then
                    __gh_rss_result="unexpected response from GitHub for review ${__gh_rss_result} ${__gh_rss_of}"
                    __gh_rss_exit=1
                fi
            fi
            ;;
        pending_review)
            _gh_pending_review_fetch __gh_rss_raw "${__gh_rss_repo}" "${__gh_rss_number}" || __gh_rss_exit=$?
            if [[ ${__gh_rss_exit} -ne 0 ]]; then
                __gh_rss_result="${__gh_rss_raw}"
            elif ! __gh_rss_result=$(jq -c '.review' <<< "${__gh_rss_raw}"); then
                __gh_rss_result="unexpected response from GitHub for pending review of pull request ${__gh_rss_number}"
                __gh_rss_exit=1
            fi
            ;;
        threads)
            _gh_threads_fetch_raw __gh_rss_raw "${__gh_rss_repo}" "${__gh_rss_number}" || __gh_rss_exit=$?
            if [[ ${__gh_rss_exit} -ne 0 ]]; then
                __gh_rss_result="${__gh_rss_raw}"
            elif ! _gh_normalize_array __gh_rss_result "${__gh_rss_raw}" _gh_normalize_graphql_review_thread; then
                __gh_rss_result="unexpected response from GitHub for review thread ${__gh_rss_result} ${__gh_rss_of}"
                __gh_rss_exit=1
            fi
            ;;
        commits)
            _gh_review_snapshot_list __gh_rss_result "${__gh_rss_pull}/commits" \
                "commits ${__gh_rss_of}" || __gh_rss_exit=$?
            # GitHub returns at most 250 commits of a pull request, so 250 may be a cut-off list.
            if [[ ${__gh_rss_exit} -eq 0 ]]; then
                local __gh_rss_cap_exit=0
                jq -e 'length >= 250' >/dev/null <<< "${__gh_rss_result}" || __gh_rss_cap_exit=$?
                if [[ ${__gh_rss_cap_exit} -eq 0 ]]; then
                    __gh_rss_result="commits ${__gh_rss_of} reached the 250-commit limit, so the list cannot be proven complete; leave it out of sections"
                    __gh_rss_exit=1
                elif [[ ${__gh_rss_cap_exit} -gt 1 ]]; then
                    __gh_rss_result="unexpected response from GitHub for commits ${__gh_rss_of}"
                    __gh_rss_exit=1
                fi
            fi
            ;;
        files)
            # GitHub lists at most 3000 files of a diff.
            _gh_review_snapshot_list __gh_rss_result "${__gh_rss_pull}/files" \
                "files ${__gh_rss_of}" 30 || __gh_rss_exit=$?
            ;;
        *) ;;
    esac

    printf -v "${__gh_rss_var}" '%s' "${__gh_rss_result}"
    return "${__gh_rss_exit}"
}

#######################################
# Get the data of one pull request as a single object with one key per section.
# Only the requested sections are fetched, and any failed section fails the
# whole call.
# Arguments:
#   $1 JSON arguments: number (required), sections (optional array, all when
#      omitted), repo / repository / owner+repo, jq_filter, suppress_errors,
#      fallback.
# Outputs:
#   The snapshot object (after optional jq_filter) on stdout.
# Returns:
#   0 on success or when fallback answered a failed gh command; 1 otherwise.
#######################################
tool_pr_review_snapshot() {
    local args="$1"

    local number jq_filter suppress_errors
    number=$(printf '%s' "${args}" | jq -r '.number // empty')
    jq_filter=$(printf '%s' "${args}" | jq -r '.jq_filter // empty')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')

    if [[ -z "${number}" ]]; then
        printf '%s\n' "Error: number is required for pr_review_snapshot"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1
    _gh_validate_jq_filter "${jq_filter}" || return 1

    # The requested section names in output order, one per line.
    local sections
    # shellcheck disable=SC2016  # jq variables, not shell vars
    if ! sections=$(printf '%s' "${args}" | jq -r '
        ["pull_request", "issue_comments", "reviews", "pending_review", "threads", "commits", "files"] as $allowed
        | (if has("sections") then .sections else $allowed end) as $requested
        | if ($requested | type) == "array" and all($requested[]; IN($allowed[]))
          then $allowed[] | select(IN($requested[]))
          else error("invalid sections") end
    ' 2>/dev/null); then
        local invalid_sections
        invalid_sections=$(jq -c '.sections' <<< "${args}" 2>/dev/null || true)
        printf '%s\n' "Error: pr_review_snapshot: sections must be an array of pull_request, issue_comments, reviews, pending_review, threads, commits, or files, got: ${invalid_sections}"
        return 1
    fi

    _gh_resolve_owner_repo_optional "${args}" || return 1
    local effective_repo=""
    # shellcheck disable=SC2154  # _GH_OWNER and _GH_REPO are set by _gh_resolve_owner_repo_optional
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    # Section data is passed to jq on stdin: patches and comment bodies can
    # exceed the size limit of a command argument.
    local section entries=""
    for section in ${sections}; do
        local value="" section_exit=0
        _gh_review_snapshot_section value "${section}" "${effective_repo}" "${number}" || section_exit=$?
        if [[ ${section_exit} -ne 0 ]]; then
            _gh_review_view_report_failure pr_review_snapshot "${section_exit}" "${value}" "${args}" "${suppress_errors}"
            return $?
        fi
        local entry
        if ! entry=$(jq -c --arg key "${section}" '{($key): .}' <<< "${value}"); then
            _gh_review_view_report_failure pr_review_snapshot 1 "failed to assemble section ${section} of pull request ${number}" "${args}" "${suppress_errors}"
            return $?
        fi
        entries+="${entry}"$'\n'
    done

    local result
    if ! result=$(jq -cs 'add // {}' <<< "${entries}"); then
        _gh_review_view_report_failure pr_review_snapshot 1 "failed to assemble the snapshot of pull request ${number}" "${args}" "${suppress_errors}"
        return $?
    fi
    _gh_post_process "${result}" "${jq_filter}" "" 0 0 false false "" "" || return $?
}
