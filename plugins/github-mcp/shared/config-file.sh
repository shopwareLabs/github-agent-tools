#!/usr/bin/env bash
# Read values from a project config file without hiding malformed JSON.

#######################################
# Read a value from a project config file.
# Arguments:
#   $1 config file path.
#   $2 jq filter producing the value.
#   $3 default when the file, key, or output is absent (default: empty).
# Outputs:
#   The value or the default on stdout. A malformed or unreadable config
#   prints an error to stderr.
# Returns:
#   0 when the value or default is printed, 1 when the file cannot be read
#   or is not exactly one JSON object or the filter fails.
#######################################
github_mcp_config_value() {
    local config_file="$1"
    local filter="$2"
    local default="${3:-}"

    if [[ ! -f "${config_file}" ]]; then
        printf '%s\n' "${default}"
        return 0
    fi

    local config
    if ! config=$(jq -cs 'if length == 1 and (.[0] | type) == "object" then .[0] else error("config must be one JSON object") end' -- "${config_file}" 2>&1); then
        printf 'Error: cannot read config %s: %s\n' "${config_file}" "${config}" >&2
        return 1
    fi

    local value
    if ! value=$(jq -r "${filter}" <<<"${config}"); then
        printf 'Error: cannot evaluate config %s: %s\n' "${config_file}" "${filter}" >&2
        return 1
    fi

    if [[ -z "${value}" ]]; then
        printf '%s\n' "${default}"
    else
        printf '%s\n' "${value}"
    fi
}
