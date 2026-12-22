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
    if ! jq -e '
        all(.[];
            type == "object"
            and (.path | type == "string" and length > 0)
            and (.line | type == "number" and . == floor)
            and ((.side // "RIGHT") == "LEFT" or (.side // "RIGHT") == "RIGHT")
            and (if ((.start_line // null) == null and (.start_side // null) == null) then true
                 else ((.start_line | type == "number" and . == floor) and (.start_side == "LEFT" or .start_side == "RIGHT")) end)
            and (if .commit_id == null then true else (.commit_id | type == "string" and length > 0) end)
        )' >/dev/null 2>&1 <<< "${comments_json}"; then
        echo "Error: each item in comments requires path and line; side and start_side must be LEFT or RIGHT; start_line and start_side must be passed together"
        return 1
    fi
    _gh_validate_jq_filter "${jq_filter}" || return 1

    _gh_resolve_owner_repo_optional "${args}" || return 1
    local effective_repo=""
    [[ -n "${_GH_OWNER}" ]] && effective_repo="${_GH_OWNER}/${_GH_REPO}"
    _gh_require_repo "${effective_repo}" || return 1
    _gh_validate_repo "${effective_repo}" || return 1

    local fetch_out
    if ! _gh_pr_anchor_fetch fetch_out "${effective_repo}" "${number}"; then
        _gh_print_fallback "${args}" && return 0
        [[ "${suppress_errors}" == "true" ]] || echo "Error: pr_review_validate: ${fetch_out}"
        return 1
    fi

    local head_sha files_pages report
    if ! head_sha=$(echo "${fetch_out}" | jq -r '.head_sha // empty' 2>/dev/null); then
        echo "Error: pr_review_validate: malformed pull request validation input"
        return 1
    fi
    if ! files_pages=$(echo "${fetch_out}" | jq -c '.files_pages // empty' 2>/dev/null); then
        echo "Error: pr_review_validate: malformed pull request validation input"
        return 1
    fi
    if [[ -z "${head_sha}" || -z "${files_pages}" ]]; then
        echo "Error: pr_review_validate: malformed pull request validation input"
        return 1
    fi

    if ! _gh_pr_anchor_validate report "${head_sha}" "${files_pages}" "${comments_json}"; then
        echo "Error: pr_review_validate: ${report}"
        return 1
    fi

    _gh_post_process "${report}" "${jq_filter}" "" 0 0 false false "" "" || return $?
}
