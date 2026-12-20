#!/usr/bin/env bash
# Label tools for gh-tooling MCP server
# Read: label_list  |  Write: label_add, label_remove (added later)

# List labels for a repository.
# Maps to: gh label list [--repo owner/repo] [--search filter] --json name,description,color
tool_label_list() {
    local args="$1"

    local repo filter jq_filter suppress_errors fallback max_lines
    repo=$(echo "${args}" | jq -r '.repo // empty')
    filter=$(echo "${args}" | jq -r '.filter // empty')
    jq_filter=$(echo "${args}" | jq -r '.jq_filter // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')
    max_lines=$(echo "${args}" | jq -r '.max_lines // empty')

    _gh_validate_jq_filter "${jq_filter}" || return 1

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "label" "list" "--json" "name,description,color")

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    if [[ -n "${filter}" ]]; then
        cmd+=("--search" "${filter}")
    fi

    log "INFO" "label_list: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw read label_list "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    _gh_post_process "${__raw}" "${jq_filter}" "" 0 0 false false "${max_lines}" "" || return $?
}

#######################################
# Add or remove list values (labels, assignees) on a PR or issue through
# gh <pr|issue> edit.
# Arguments:
#   $1 JSON args string; $2 list parameter name (labels or assignees);
#   $3 gh edit flag per value, e.g. --add-label or --remove-assignee,
#   $4 tool name, for the lookup log and the pull request refusal. With type
#   issue, the number is looked up first and a pull request is refused before
#   gh edit runs.
# Outputs:
#   gh's output on stdout (its stderr when stdout is empty); on failure the
#   fallback text when one is set, otherwise gh's stdout and stderr unless
#   suppress_errors is set, or a validation error. With type issue, a pull
#   request number prints "Error: number <n> is a pull request, not an issue.
#   Use <tool> with type 'pr'." and an unreadable lookup answer prints an
#   error; both ignore fallback and suppress_errors. A failed lookup prints
#   the fallback when one is set (it wins over suppress_errors), otherwise
#   gh's stdout and stderr unless suppress_errors is set; gh edit does not run.
# Returns:
#   0 on success or when the fallback answers, including a failed lookup;
#   1 on a validation error; with type issue also 1 on a pull request number,
#   an unreadable lookup answer, or a failed lookup without a fallback; gh
#   edit's exit status when it fails without a fallback.
#######################################
_gh_edit_list_param() {
    local args="$1" param_name="$2" gh_flag="$3" tool_name="$4"

    local number type values_json repo suppress_errors fallback
    number=$(printf '%s' "${args}" | jq -r '.number // empty')
    type=$(printf '%s' "${args}" | jq -r '.type // empty')
    values_json=$(printf '%s' "${args}" | jq -c ".${param_name} // []")
    repo=$(printf '%s' "${args}" | jq -r '.repo // empty')
    suppress_errors=$(printf '%s' "${args}" | jq -r '.suppress_errors // false')
    fallback=$(printf '%s' "${args}" | jq -r '.fallback // empty')

    if [[ -z "${number}" ]]; then
        printf 'Error: number is required\n'
        return 1
    fi
    _gh_validate_number "${number}" "number" || return 1

    if [[ -z "${type}" ]]; then
        printf 'Error: type is required (pr or issue)\n'
        return 1
    fi
    if [[ "${type}" != "pr" && "${type}" != "issue" ]]; then
        printf 'Error: type must be '\''pr'\'' or '\''issue'\'', got: '\''%s'\''\n' "${type}"
        return 1
    fi

    if [[ "${values_json}" == "[]" ]]; then
        printf 'Error: %s array is required and must not be empty\n' "${param_name}"
        return 1
    fi

    local effective_repo
    effective_repo=$(_gh_resolve_repo "${repo}")

    local -a cmd=("gh" "${type}" "edit" "${number}")

    while IFS= read -r val; do
        cmd+=("${gh_flag}" "${val}")
    done < <(printf '%s' "${values_json}" | jq -r '.[]')

    if [[ -n "${effective_repo}" ]]; then
        _gh_validate_repo "${effective_repo}" || return 1
        cmd+=("--repo" "${effective_repo}")
    fi

    if [[ "${type}" == "issue" ]]; then
        _gh_require_issue "${tool_name}" "${number}" "${effective_repo}" "Use ${tool_name} with type 'pr'." "${suppress_errors}" "${fallback}" \
            || { [[ $? -eq 2 ]] && return 0; return 1; }
    fi

    log "INFO" "${param_name}: ${cmd[*]}"
    local __raw __exit=0
    _gh_run_split __raw write "${param_name}" "${cmd[@]}" || __exit=$?
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { printf '%s\n' "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || printf '%s\n' "${__raw}"; return ${__exit}
    fi
    [[ -n "${__raw}" ]] && printf '%s\n' "${__raw}"
    return 0
}

tool_label_add() { _gh_edit_list_param "$1" "labels" "--add-label" "label_add"; }
tool_label_remove() { _gh_edit_list_param "$1" "labels" "--remove-label" "label_remove"; }
