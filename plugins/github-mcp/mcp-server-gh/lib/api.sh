#!/usr/bin/env bash
# Raw GitHub API tool for gh-tooling MCP server
# Tools: api

source "$(dirname "${BASH_SOURCE[0]}")/../../shared/api-tool-rules.sh"

# Read-only API tool. Refuses every method but GET, then runs tool_api.
# Used by the read server to prevent write operations through the API escape hatch.
tool_api_read() {
    local args="$1"

    local method
    method=$(printf '%s' "${args}" | jq -r '.method // "GET"')

    if [[ "${method}" != "GET" ]]; then
        printf '%s\n' "Error: the read-only api tool only supports GET requests. Method '${method}' is not allowed. Use the gh-tooling-write server's api tool for ${method} requests."
        return 1
    fi

    tool_api "${args}"
}

# Execute a raw GitHub API call using gh api.
# Use this as an escape hatch when specific tools don't cover your use case.
# Maps to: gh api <endpoint> [-X METHOD] [--input -] [--jq <filter>] [--paginate]
#
# Common endpoints (relative to https://api.github.com/):
#   repos/{owner}/{repo}/pulls/{number}/files
#   repos/{owner}/{repo}/issues/{number}/timeline
#   repos/{owner}/{repo}/actions/runs/{run_id}/jobs
#   repos/{owner}/{repo}/pulls/comments/{comment_id}
#   search/issues (use -f q="..." for query params)
# A GET request builds the result the way read tools do.
tool_api() {
    local args="$1" mode="write"

    local endpoint method has_body jq_filter paginate fields suppress_errors fallback max_lines tail_lines
    endpoint=$(echo "${args}" | jq -r '.endpoint // empty')
    method=$(printf '%s' "${args}" | jq -r '.method // empty')
    has_body=$(github_mcp_api_has_body "${args}")
    jq_filter=$(echo "${args}" | jq -r '.jq_filter // empty')
    paginate=$(echo "${args}" | jq -r '.paginate // false')
    fields=$(echo "${args}" | jq -r '.fields // empty')
    suppress_errors=$(echo "${args}" | jq -r '.suppress_errors // false')
    fallback=$(echo "${args}" | jq -r '.fallback // empty')
    max_lines=$(echo "${args}" | jq -r '.max_lines // empty')
    tail_lines=$(echo "${args}" | jq -r '.tail_lines // empty')

    if [[ -z "${endpoint}" ]]; then
        echo "Error: endpoint is required for api"
        return 1
    fi

    # Basic endpoint safety check - must not be empty or start with shell metacharacters.
    # Array-based execution (not eval) makes actual injection impossible, but reject obvious
    # cases for clarity. gh will reject any invalid API paths itself.
    if [[ -z "${endpoint// /}" ]]; then
        echo "Error: endpoint must not be empty or whitespace-only"
        return 1
    fi

    method=$(github_mcp_api_effective_method "${method}" "${has_body}" "true")

    case "${method}" in
        GET|POST|PATCH|PUT|DELETE) ;;
        *)
            echo "Error: method must be GET, POST, PATCH, PUT, or DELETE, got: '${method}'"
            return 1
            ;;
    esac
    [[ "${method}" == "GET" ]] && mode="read"

    _gh_validate_jq_filter "${jq_filter}" || return 1

    local fields_jq=""
    if [[ -n "${fields}" ]]; then
        local field rest="${fields},"
        local -a field_names=()
        while [[ -n "${rest}" ]]; do
            field="${rest%%,*}"
            rest="${rest#*,}"
            field="${field#"${field%%[![:space:]]*}"}"
            field="${field%"${field##*[![:space:]]}"}"
            if [[ -z "${field}" ]]; then
                echo "Error: Invalid fields: pass comma-separated field names (e.g. 'id,created_at'), got: '${fields}'"
                return 1
            fi
            field_names+=("${field}")
        done
        fields_jq=$(jq -crn '$ARGS.positional
            | map("\(@json): .[\(@json)]")
            | "{" + join(", ") + "}" as $selection
            | "if type == \"array\" then map(\($selection)) else \($selection) end"' \
            --args -- "${field_names[@]}") || {
            echo "Error: could not build a jq selection for fields: '${fields}'"
            return 1
        }
    fi

    local jq_expression="${jq_filter}"
    if [[ -n "${fields_jq}" ]]; then
        if [[ -n "${jq_filter}" ]]; then
            jq_expression="(${fields_jq}) | (
${jq_filter}
)"
        else
            jq_expression="${fields_jq}"
        fi
    fi

    local -a cmd=("gh" "api" "${endpoint}")

    # The endpoint is caller-chosen, so the response may be raw non-JSON (job logs,
    # raw file contents), which gh refuses to print when it carries ESC bytes.
    _gh_probe_allow_escape_flag
    [[ -n "${_GH_ALLOW_ESCAPE_FLAG}" ]] && cmd+=("${_GH_ALLOW_ESCAPE_FLAG}")

    # gh turns a request with --input into a POST unless -X is given.
    [[ "${method}" != "GET" || "${has_body}" == "true" ]] && cmd+=("-X" "${method}")
    [[ "${has_body}" == "true" ]] && cmd+=("--input" "-")
    [[ "${paginate}" == "true" ]] && cmd+=("--paginate")
    [[ -n "${jq_expression}" ]] && cmd+=("--jq" "${jq_expression}")

    log "INFO" "api: ${cmd[*]}"
    local __raw __exit=0
    # Stream the payload straight to gh so a string body keeps its exact bytes.
    if [[ "${has_body}" == "true" ]]; then
        _gh_run_split __raw "${mode}" api "${cmd[@]}" < <(printf '%s' "${args}" | jq -jr '.body') || __exit=$?
    else
        _gh_run_split __raw "${mode}" api "${cmd[@]}" || __exit=$?
    fi
    if [[ ${__exit} -ne 0 ]]; then
        [[ -n "${fallback}" ]] && { echo "${fallback}"; return 0; }
        [[ "${suppress_errors}" == "true" ]] || echo "${__raw}"; return ${__exit}
    fi
    # Strip before post-processing so max_lines and tail_lines count lines of
    # text rather than lines padded with colour codes.
    __raw=$(_gh_strip_ansi "${__raw}")
    _gh_post_process "${__raw}" "" "" 0 0 false false "${max_lines}" "${tail_lines}" || return $?
}
