#!/usr/bin/env bash
# Resolve the project config file across linked git worktrees.

source "$(dirname "${BASH_SOURCE[0]}")/config-dirs.sh"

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
# Derive the main checkout root from the first worktree list porcelain record.
# The record qualifies only when it is not bare and its path has a .git entry.
# Later records are never read.
# Globals:
#   _GITHUB_MCP_OUT, _GITHUB_MCP_STATUS (read, set by _github_mcp_git_capture);
#   _GITHUB_MCP_MAIN_ROOT (set)
# Arguments:
#   $1 worktree root.
# Returns:
#   0 when a usable main checkout root is set, 1 otherwise.
#######################################
_github_mcp_worktree_main_root() {
    local worktree_root="$1"
    local line
    local record_root=""
    local is_bare="false"

    _github_mcp_git_capture "${worktree_root}" worktree list --porcelain
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]]; then
        return 1
    fi

    while IFS= read -r line; do
        if [[ -z "${line}" ]]; then
            break
        fi
        if [[ -z "${record_root}" && "${line}" == "worktree "* ]]; then
            record_root="${line#worktree }"
        elif [[ "${line}" == "bare" ]]; then
            is_bare="true"
        fi
    done <<< "${_GITHUB_MCP_OUT}"

    if [[ -z "${record_root}" || "${is_bare}" == "true" ]]; then
        return 1
    fi
    if [[ ! -e "${record_root%/}/.git" ]]; then
        return 1
    fi

    _GITHUB_MCP_MAIN_ROOT="${record_root}"
    return 0
}

#######################################
# Resolve the config file for an anchor directory, following linked worktrees.
#
# MCP_GH_TOOLING_CONFIG wins before any git call. Otherwise the anchor is
# resolved to its git worktree root and locations are searched in order: host
# directories from github_mcp_config_dirs, editor directories, then the root
# file. When the root has a regular .git file and no config, the first
# `git worktree list --porcelain` record supplies the main checkout root, which
# is searched the same way only when the record is not bare and its path has a
# .git entry. Results never merge.
#
# Limitations: newline paths, hand-edited or copied .git metadata, and
# core.worktree redirection are unsupported. Bare, modern-submodule, and
# separate-git-dir worktrees get no inheritance; use MCP_GH_TOOLING_CONFIG to
# select a file explicitly. When git fails or is unavailable, the anchor is
# searched as-is with no fallback.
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

    if [[ -z "${anchor}" ]]; then
        return 1
    fi

    local search_root="${anchor}"
    local git_resolved="false"
    _github_mcp_git_capture "${anchor}" rev-parse --show-toplevel
    if [[ "${_GITHUB_MCP_STATUS}" == "0" && -n "${_GITHUB_MCP_OUT}" ]]; then
        search_root="${_GITHUB_MCP_OUT}"
        git_resolved="true"
    fi

    local local_config=""
    if local_config=$(_github_mcp_find_config "${search_root}" "${host}" "${config_name}"); then
        printf '%s\n' "${local_config}"
        return 0
    fi

    if [[ "${git_resolved}" != "true" || ! -f "${search_root%/}/.git" ]]; then
        return 1
    fi

    if ! _github_mcp_worktree_main_root "${search_root}"; then
        return 1
    fi

    local main_config=""
    if main_config=$(_github_mcp_find_config "${_GITHUB_MCP_MAIN_ROOT}" "${host}" "${config_name}"); then
        printf '%s\n' "${main_config}"
        return 0
    fi
    return 1
}
