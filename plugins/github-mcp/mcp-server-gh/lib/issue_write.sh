#!/usr/bin/env bash
# Issue write tools for gh-tooling MCP server (write operations)
# Tools: issue_create, issue_edit, issue_close, issue_reopen, issue_comment

# Create a new issue.
# Maps to: gh issue create --title ... [--body ...] [--label X]... [--assignee X]...
#          [--milestone ...] [--project ...] [--repo ...]
tool_issue_create() {
    local args="$1"

    local title body milestone project repo suppress_errors fallback
    title=$(echo "${args}" | jq -r '.title // empty')
    body=$(echo "${args}" | jq -r '.body // empty')
    milestone=$(echo "${args}" | jq -r '.milestone // empty')
    project=$(echo "${args}" | jq -r '.project // empty')
    repo=$(echo "${args}" | jq -r '.repo // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')

    if [[ -z "${title}" ]]; then
        echo "Error: title is required for issue_create"
        return 1
    fi

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "issue" "create" "--title" "${title}")

    [[ -n "${body}" ]] && cmd+=("--body" "${body}")
    [[ -n "${milestone}" ]] && cmd+=("--milestone" "${milestone}")
    [[ -n "${project}" ]] && cmd+=("--project" "${project}")

    local labels_json
    labels_json=$(echo "${args}" | jq -c '.labels // []')
    if [[ "${labels_json}" != "[]" ]]; then
        while IFS= read -r label; do
            cmd+=("--label" "${label}")
        done < <(echo "${labels_json}" | jq -r '.[]')
    fi

    local assignees_json
    assignees_json=$(echo "${args}" | jq -c '.assignees // []')
    if [[ "${assignees_json}" != "[]" ]]; then
        while IFS= read -r assignee; do
            cmd+=("--assignee" "${assignee}")
        done < <(echo "${assignees_json}" | jq -r '.[]')
    fi

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    log "INFO" "issue_create: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write issue_create "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    echo "${__raw}"
}

# Edit an existing issue's metadata: title, body, labels, assignees, milestone.
# Maps to: gh issue edit <number> [--title ...] [--body ...] [--add-label X]...
#          [--add-assignee X]... [--milestone ...] [--repo ...]
tool_issue_edit() {
    local args="$1"

    local number title body milestone repo suppress_errors fallback
    number=$(echo "${args}" | jq -r '.number // empty')
    title=$(echo "${args}" | jq -r '.title // empty')
    body=$(echo "${args}" | jq -r '.body // empty')
    milestone=$(echo "${args}" | jq -r '.milestone // empty')
    repo=$(echo "${args}" | jq -r '.repo // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for issue_edit"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "issue" "edit" "${number}")

    [[ -n "${title}" ]] && cmd+=("--title" "${title}")
    [[ -n "${body}" ]] && cmd+=("--body" "${body}")
    [[ -n "${milestone}" ]] && cmd+=("--milestone" "${milestone}")

    local labels_json
    labels_json=$(echo "${args}" | jq -c '.labels // []')
    if [[ "${labels_json}" != "[]" ]]; then
        while IFS= read -r label; do
            cmd+=("--add-label" "${label}")
        done < <(echo "${labels_json}" | jq -r '.[]')
    fi

    local assignees_json
    assignees_json=$(echo "${args}" | jq -c '.assignees // []')
    if [[ "${assignees_json}" != "[]" ]]; then
        while IFS= read -r assignee; do
            cmd+=("--add-assignee" "${assignee}")
        done < <(echo "${assignees_json}" | jq -r '.[]')
    fi

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    _gh_require_issue "issue_edit" "${number}" "${effective_repo}" "Use pr_edit." "${suppress_errors}" "${fallback}" \
        || { [[ $? -eq 2 ]] && return 0; return 1; }

    log "INFO" "issue_edit: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write issue_edit "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    echo "${__raw}"
}

#######################################
# Close an issue, optionally posting a closing comment.
# Globals:
#   GH_DEFAULT_REPO (read)
# Arguments:
#   $1 JSON object: number (required); reason (completed, not_planned, or
#      duplicate), comment, repo, suppress_errors, fallback (all optional).
#      The schema validator enforces the reason values; not_planned goes to
#      gh as "not planned". gh posts comment before it closes the issue.
# Outputs:
#   An error message for a missing or invalid number or an invalid repo. For a
#   pull request number, "Error: number <n> is a pull request, not an issue.
#   Use pr_close."; an unreadable lookup answer also prints an error. Both
#   ignore fallback and suppress_errors, and gh issue close does not run. When
#   the lookup fails, the fallback if set, else gh's output unless
#   suppress_errors is true, and gh issue close does not run. On success, gh's
#   confirmation. When gh issue close fails, the fallback if set, else gh's
#   output unless suppress_errors is true.
# Returns:
#   0 on success, or when fallback is set and the lookup or gh issue close
#   fails; 1 when number is missing or invalid, repo is invalid, number is a
#   pull request, the lookup answer is unreadable, or the lookup fails without
#   a fallback; otherwise gh issue close's exit status.
#######################################
tool_issue_close() {
    local args="$1"

    local number reason comment repo suppress_errors fallback
    number=$(echo "${args}" | jq -r '.number // empty')
    reason=$(echo "${args}" | jq -r '.reason // empty')
    comment=$(echo "${args}" | jq -r '.comment // empty')
    repo=$(echo "${args}" | jq -r '.repo // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for issue_close"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    # gh takes "not planned" with a space; the tool schema spells it not_planned
    [[ "${reason}" == "not_planned" ]] && reason="not planned"

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "issue" "close" "${number}")

    [[ -n "${reason}" ]] && cmd+=("--reason" "${reason}")
    [[ -n "${comment}" ]] && cmd+=("--comment" "${comment}")

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    _gh_require_issue "issue_close" "${number}" "${effective_repo}" "Use pr_close." "${suppress_errors}" "${fallback}" \
        || { [[ $? -eq 2 ]] && return 0; return 1; }

    log "INFO" "issue_close: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write issue_close "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    echo "${__raw}"
}

# Reopen a closed issue.
# Maps to: gh issue reopen <number> [--repo ...]
tool_issue_reopen() {
    local args="$1"

    local number repo suppress_errors fallback
    number=$(echo "${args}" | jq -r '.number // empty')
    repo=$(echo "${args}" | jq -r '.repo // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for issue_reopen"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "issue" "reopen" "${number}")

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    _gh_require_issue "issue_reopen" "${number}" "${effective_repo}" "Use pr_reopen." "${suppress_errors}" "${fallback}" \
        || { [[ $? -eq 2 ]] && return 0; return 1; }

    log "INFO" "issue_reopen: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write issue_reopen "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    echo "${__raw}"
}

# Post a comment on an issue.
# Maps to: gh issue comment <number> --body ... [--repo ...]
tool_issue_comment() {
    local args="$1"

    local number body repo suppress_errors fallback
    number=$(echo "${args}" | jq -r '.number // empty')
    body=$(echo "${args}" | jq -r '.body // empty')
    repo=$(echo "${args}" | jq -r '.repo // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')

    if [[ -z "${number}" ]]; then
        echo "Error: number is required for issue_comment"
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    if [[ -z "${body}" ]]; then
        echo "Error: body is required for issue_comment"
        return 1
    fi

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "issue" "comment" "${number}" "--body" "${body}")

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    _gh_require_issue "issue_comment" "${number}" "${effective_repo}" "Use pr_comment." "${suppress_errors}" "${fallback}" \
        || { [[ $? -eq 2 ]] && return 0; return 1; }

    log "INFO" "issue_comment: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write issue_comment "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    echo "${__raw}"
}
