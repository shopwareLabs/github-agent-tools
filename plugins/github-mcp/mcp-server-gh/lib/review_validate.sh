#!/usr/bin/env bash
# Review anchor validation read tool for gh-tooling MCP server
# Tools: pr_review_validate

#######################################
# Validate inline review comment anchors before a review write.
# Reads the PR head and every files page, then asks the shared anchor helper
# for one result per input comment. Invalid and unknown anchors are successful
# report entries; a failed fetch or malformed response is a tool error.
# Arguments:
#   $1 JSON arguments: number (required), comments (array, required), repo /
#      repository / owner+repo, jq_filter, suppress_errors, fallback.
# Outputs:
#   The validation report JSON (or its jq_filter result) on stdout.
# Returns:
#   0 on success, including reports with invalid or unknown entries; nonzero
#   on an input error, fetch failure, or malformed response.
#######################################
tool_pr_review_validate() {
    local args="$1"

    local number comments_json jq_filter suppress_errors
    number=$(echo "${args}" | jq -r '.number // empty')
    jq_filter=$(echo "${args}" | jq -r '.jq_filter // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for pr_review_validate"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    if ! comments_json=$(echo "${args}" | jq -ce '
        if has("comments") then .comments else error("missing") end
        | if type == "array" then . else error("not an array") end
    ' 2>/dev/null); then
        echo "Error: comments must be an array for pr_review_validate"
        return 1
    fi
    if ! _gh_pr_anchor_items_valid "${comments_json}"; then
        echo "Error: each item in comments requires a non-empty path and a non-empty commit_id when present"
        return 1
    fi
    _gh_validate_jq_filter "${jq_filter}" || return 1

    _gh_resolve_owner_repo_optional "${args}" || return 1
    local effective_repo=""
    # shellcheck disable=SC2154  # _GH_OWNER and _GH_REPO are set by _gh_resolve_owner_repo_optional
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local fetch_out fetch_exit=0
    _gh_pr_anchor_fetch fetch_out "${effective_repo}" "${number}" || fetch_exit=$?
    if [[ ${fetch_exit} -ne 0 ]]; then
        if [[ ${fetch_exit} -eq 2 ]]; then
            _gh_print_fallback "${args}" && return 0
        fi
        [[ "${suppress_errors}" == "true" ]] || echo "Error: pr_review_validate: ${fetch_out}"
        return 1
    fi

    local head_sha files_pages report
    head_sha=$(echo "${fetch_out}" | jq -r '.head_sha // empty')
    files_pages=$(echo "${fetch_out}" | jq -c '.files_pages // empty')

    if ! _gh_pr_anchor_validate report "${head_sha}" "${files_pages}" "${comments_json}"; then
        echo "Error: pr_review_validate: ${report}"
        return 1
    fi

    _gh_post_process "${report}" "${jq_filter}" "" 0 0 false false "" "" || return $?
}
