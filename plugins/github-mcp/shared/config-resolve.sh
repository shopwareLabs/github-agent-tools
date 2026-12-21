#!/usr/bin/env bash
# Resolve the project config file across linked git worktrees.

source "$(dirname "${BASH_SOURCE[0]}")/config-dirs.sh"

#######################################
# Resolve a directory to its physical path, rejecting empty and nonexistent
# paths.
# Globals:
#   _GITHUB_MCP_PHYSICAL (set)
# Arguments:
#   $1 directory path.
# Returns:
#   0 when resolved, 1 when the path is invalid or cannot be entered.
#######################################
_github_mcp_physical_dir() {
    local path="$1"

    if [[ -z "${path}" ]]; then
        return 1
    fi

    local physical
    physical=$(CDPATH='' cd -P -- "${path}" 2>/dev/null && pwd -P) || return 1
    if [[ -z "${physical}" ]]; then
        return 1
    fi

    _GITHUB_MCP_PHYSICAL="${physical}"
    return 0
}

#######################################
# Resolve a path reported by git to its physical path. Relative paths resolve
# against the given base directory.
# Globals:
#   _GITHUB_MCP_PHYSICAL (set)
# Arguments:
#   $1 path reported by git.
#   $2 base directory for relative paths.
# Returns:
#   0 when resolved, 1 when the path is invalid or cannot be entered.
#######################################
_github_mcp_git_path() {
    local path="$1"
    local base="$2"

    if [[ "${path}" != /* ]]; then
        path="${base}/${path}"
    fi

    if ! _github_mcp_physical_dir "${path}"; then
        return 1
    fi
    return 0
}

#######################################
# Run git in a directory with repository-locating variables unset and discard
# stderr.
# Globals:
#   _GITHUB_MCP_OUT, _GITHUB_MCP_STATUS (set)
# Arguments:
#   $1 directory for git -C, followed by git arguments.
# Returns:
#   0 always; the git exit status is stored in _GITHUB_MCP_STATUS.
#######################################
_github_mcp_git_capture() {
    local directory="$1"
    shift

    local status=0
    _GITHUB_MCP_OUT=$(
        unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
        git -C "${directory}" "$@" 2>/dev/null
    ) || status=$?
    _GITHUB_MCP_STATUS="${status}"
    return 0
}

#######################################
# Print a candidate file path when it is an existing file.
# Arguments:
#   $1 candidate path.
# Outputs:
#   The path and newline on stdout when it exists.
# Returns:
#   0 when it exists, 1 otherwise.
#######################################
_github_mcp_try_file() {
    if [[ -f "$1" ]]; then
        printf '%s\n' "$1"
        return 0
    fi
    return 1
}

#######################################
# Search one directory tree for the config file in priority order: host
# directories, editor directories, then the root file.
# Arguments:
#   $1 root directory, $2 active host, $3 config file name.
# Outputs:
#   Selected path and newline on stdout when found.
# Returns:
#   0 when found, 1 otherwise.
#######################################
_github_mcp_find_config() {
    local root="$1"
    local host="$2"
    local config_name="$3"
    local base="${root%/}"

    local dir
    local candidate
    while IFS= read -r dir; do
        candidate="${base}/${dir}/${config_name}"
        if _github_mcp_try_file "${candidate}"; then
            return 0
        fi
    done < <(github_mcp_config_dirs "${host}")

    for dir in .zed .windsurf .kiro .cursor .cline .amazonq .aiassistant; do
        candidate="${base}/${dir}/${config_name}"
        if _github_mcp_try_file "${candidate}"; then
            return 0
        fi
    done

    candidate="${base}/${config_name}"
    if _github_mcp_try_file "${candidate}"; then
        return 0
    fi
    return 1
}

#######################################
# Resolve the config file for an anchor directory, following linked worktrees.
#
# MCP_GH_TOOLING_CONFIG wins before any git call. Otherwise the anchor is
# canonicalized to its git worktree root and locations are searched in order:
# host directories from github_mcp_config_dirs, editor directories, then the
# root file. When the root is a linked worktree with no local config, the same
# search runs at the main worktree root.
# Known limitations: a git safe.directory refusal is treated as git failure
# and searches the anchor itself without worktree fallback. A worktree of a
# repository with a separate git dir has no main-root fallback.
# Globals:
#   MCP_GH_TOOLING_CONFIG (read)
# Arguments:
#   $1 anchor directory.
#   $2 active host name for github_mcp_config_dirs.
#   $3 config file name.
# Outputs:
#   Selected path and newline on stdout when found; nothing otherwise.
#   Git diagnostics are discarded; nothing is written to stderr.
# Returns:
#   0 when found, 1 when no config exists, 2 when MCP_GH_TOOLING_CONFIG is
#   nonempty but its file is missing.
#######################################
github_mcp_resolve_config() {
    local anchor="$1"
    local host="$2"
    local config_name="$3"

    local override="${MCP_GH_TOOLING_CONFIG:-}"
    if [[ -n "${override}" ]]; then
        local override_path
        if [[ "${override}" == /* ]]; then
            override_path="${override}"
        else
            if [[ -z "${anchor}" ]]; then
                return 2
            fi
            override_path="${anchor%/}/${override}"
        fi
        if [[ -f "${override_path}" ]]; then
            printf '%s\n' "${override_path}"
            return 0
        fi
        return 2
    fi

    if ! _github_mcp_physical_dir "${anchor}"; then
        return 1
    fi
    local physical_anchor="${_GITHUB_MCP_PHYSICAL}"

    local worktree_root="${physical_anchor}"
    _github_mcp_git_capture "${physical_anchor}" rev-parse --is-inside-work-tree --show-toplevel
    if [[ "${_GITHUB_MCP_STATUS}" == "0" ]]; then
        local probe_body="${_GITHUB_MCP_OUT}"
        local inside="${probe_body%%$'\n'*}"
        local toplevel=""
        if [[ "${probe_body}" == *$'\n'* ]]; then
            toplevel="${probe_body#*$'\n'}"
        fi
        if [[ "${inside}" == "true" ]] && [[ -n "${toplevel}" ]]; then
            if _github_mcp_physical_dir "${toplevel}"; then
                worktree_root="${_GITHUB_MCP_PHYSICAL}"
            fi
        fi
    fi

    local local_config=""
    if local_config=$(_github_mcp_find_config "${worktree_root}" "${host}" "${config_name}"); then
        printf '%s\n' "${local_config}"
        return 0
    fi

    _github_mcp_git_capture "${worktree_root}" rev-parse --git-dir --git-common-dir
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]]; then
        return 1
    fi

    local git_dir_raw=""
    local common_dir_raw=""
    {
        IFS= read -r git_dir_raw
        IFS= read -r common_dir_raw
    } <<< "${_GITHUB_MCP_OUT}"
    if [[ -z "${git_dir_raw}" ]] || [[ -z "${common_dir_raw}" ]]; then
        return 1
    fi
    if [[ ! -f "${worktree_root}/.git" ]]; then
        return 1
    fi

    if ! _github_mcp_git_path "${git_dir_raw}" "${worktree_root}"; then
        return 1
    fi
    local git_dir="${_GITHUB_MCP_PHYSICAL}"
    if ! _github_mcp_git_path "${common_dir_raw}" "${worktree_root}"; then
        return 1
    fi
    local common_dir="${_GITHUB_MCP_PHYSICAL}"

    if [[ "${git_dir%/*}" != "${common_dir}/worktrees" ]]; then
        return 1
    fi

    _github_mcp_git_capture "${worktree_root}" worktree list --porcelain
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]]; then
        return 1
    fi

    local candidate_raw=""
    local first_block="true"
    local first_bare="false"
    local root_listed="false"
    local seen_candidate="false"
    local line
    while IFS= read -r line; do
        case "${line}" in
            worktree\ *)
                if [[ "${seen_candidate}" == "false" ]]; then
                    candidate_raw="${line#worktree }"
                    seen_candidate="true"
                fi
                if _github_mcp_physical_dir "${line#worktree }"; then
                    if [[ "${_GITHUB_MCP_PHYSICAL}" == "${worktree_root}" ]]; then
                        root_listed="true"
                    fi
                fi
                ;;
            bare)
                if [[ "${first_block}" == "true" ]]; then
                    first_bare="true"
                fi
                ;;
            "")
                first_block="false"
                ;;
        esac
    done <<< "${_GITHUB_MCP_OUT}"

    if [[ "${first_bare}" == "true" ]] || [[ "${root_listed}" != "true" ]] || [[ -z "${candidate_raw}" ]]; then
        return 1
    fi

    if ! _github_mcp_physical_dir "${candidate_raw}"; then
        return 1
    fi
    local candidate="${_GITHUB_MCP_PHYSICAL}"
    if [[ "${candidate}" == "${worktree_root}" ]]; then
        return 1
    fi
    if [[ ! -e "${candidate}/.git" ]]; then
        return 1
    fi

    _github_mcp_git_capture "${candidate}" rev-parse --is-bare-repository --is-inside-work-tree --git-common-dir
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]]; then
        return 1
    fi
    local candidate_bare=""
    local candidate_inside=""
    local candidate_common_raw=""
    {
        IFS= read -r candidate_bare
        IFS= read -r candidate_inside
        IFS= read -r candidate_common_raw
    } <<< "${_GITHUB_MCP_OUT}"
    if [[ "${candidate_bare}" != "false" ]] || [[ "${candidate_inside}" != "true" ]] || [[ -z "${candidate_common_raw}" ]]; then
        return 1
    fi
    if ! _github_mcp_git_path "${candidate_common_raw}" "${candidate}"; then
        return 1
    fi
    if [[ "${_GITHUB_MCP_PHYSICAL}" != "${common_dir}" ]]; then
        return 1
    fi

    _github_mcp_git_capture "${candidate}" rev-parse --show-toplevel
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]]; then
        return 1
    fi
    local candidate_top="${_GITHUB_MCP_OUT}"
    if [[ -z "${candidate_top}" ]]; then
        return 1
    fi
    if ! _github_mcp_physical_dir "${candidate_top}"; then
        return 1
    fi
    if [[ "${_GITHUB_MCP_PHYSICAL}" != "${candidate}" ]]; then
        return 1
    fi

    local main_config=""
    if main_config=$(_github_mcp_find_config "${candidate}" "${host}" "${config_name}"); then
        printf '%s\n' "${main_config}"
        return 0
    fi
    return 1
}
