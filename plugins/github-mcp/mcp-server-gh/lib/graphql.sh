#!/usr/bin/env bash
# Shared GraphQL helpers for gh-tooling MCP servers

#######################################
# Run one gh api graphql command and classify the result. An empty stdout, an
# `errors` field, or stdout that is not JSON each count as a failure. stdout
# alone is parsed; stderr only explains a failed call, so a warning on a
# successful call never fails it.
# Arguments:
#   $1 name of the caller's variable that receives the result,
#   $2... the gh command and its arguments.
# Outputs:
#   Nothing on stdout; the result goes to the variable named by $1.
# Returns:
#   0 with the response JSON in the variable. Otherwise gh's exit status (1
#   when gh exited 0) with the problem text in the variable.
#######################################
_gh_graphql_request() {
    local __gh_gq_var="$1"
    shift
    local __gh_gq_out __gh_gq_err __gh_gq_exit=0 __gh_gq_problem=""

    _gh_command_output __gh_gq_out __gh_gq_err "$@" || __gh_gq_exit=$?
    if [[ ${__gh_gq_exit} -ne 0 ]]; then
        __gh_gq_problem="${__gh_gq_out}"
    elif [[ -z "${__gh_gq_out}" ]]; then
        __gh_gq_problem="GitHub returned no output"
    elif ! __gh_gq_problem=$(printf '%s' "${__gh_gq_out}" | jq -r 'if (.errors // empty) then "GraphQL errors: \(.errors | tostring)" else empty end' 2>/dev/null); then
        __gh_gq_problem="unparseable response: ${__gh_gq_out}"
    fi

    if [[ -n "${__gh_gq_problem}" ]]; then
        [[ ${__gh_gq_exit} -ne 0 ]] || __gh_gq_exit=1
        printf -v "${__gh_gq_var}" '%s' "${__gh_gq_problem}"
        return "${__gh_gq_exit}"
    fi
    printf -v "${__gh_gq_var}" '%s' "${__gh_gq_out}"
}
