#!/usr/bin/env bash
# Shared GraphQL helpers for gh-tooling MCP servers

#######################################
# Run one gh api graphql command and classify the result. A failed gh command
# returns 2 so callers can apply their fallback. When gh exits nonzero but its
# stdout carries a GraphQL `errors` payload (gh exits 1 with that JSON on stdout
# and the message on stderr), the rejection returns 1 so it surfaces regardless
# of fallback. When gh exits 0 but stdout is empty, carries an `errors` field,
# or is not JSON, the call also returns 1. stdout alone is parsed; stderr only
# explains a failed call, so a warning on a successful call never fails it.
# Arguments:
#   $1 name of the caller's variable that receives the result,
#   $2... the gh command and its arguments.
# Outputs:
#   Nothing on stdout; the result goes to the variable named by $1.
# Returns:
#   0 with the response JSON in the variable. 2 when the gh command failed, 1
#   when stdout carried a GraphQL `errors` payload or, with gh exiting 0, was
#   empty or not JSON, with the problem text in the variable.
#######################################
_gh_graphql_request() {
    local __gh_gq_var="$1"
    shift
    local __gh_gq_out __gh_gq_err __gh_gq_exit=0 __gh_gq_problem=""

    _gh_capture_split __gh_gq_out __gh_gq_err "$@" || __gh_gq_exit=$?

    if [[ ${__gh_gq_exit} -ne 0 ]]; then
        if [[ -n "${__gh_gq_out}" ]] \
            && __gh_gq_problem=$(printf '%s' "${__gh_gq_out}" | jq -r 'if (.errors // empty) then "GraphQL errors: \(.errors | tostring)" else empty end' 2>/dev/null) \
            && [[ -n "${__gh_gq_problem}" ]]; then
            printf -v "${__gh_gq_var}" '%s' "${__gh_gq_problem}"
            return 1
        fi
        printf -v "${__gh_gq_var}" '%s' "${__gh_gq_err:-${__gh_gq_out:-gh failed with exit ${__gh_gq_exit} and no output}}"
        return 2
    fi

    if [[ -z "${__gh_gq_out}" ]]; then
        __gh_gq_problem="GitHub returned no output"
    elif ! __gh_gq_problem=$(printf '%s' "${__gh_gq_out}" | jq -r 'if (.errors // empty) then "GraphQL errors: \(.errors | tostring)" else empty end' 2>/dev/null); then
        __gh_gq_problem="unparseable response: ${__gh_gq_out}"
    fi

    if [[ -n "${__gh_gq_problem}" ]]; then
        printf -v "${__gh_gq_var}" '%s' "${__gh_gq_problem}"
        return 1
    fi
    printf -v "${__gh_gq_var}" '%s' "${__gh_gq_out}"
}
