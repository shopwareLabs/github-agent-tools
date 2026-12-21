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
    # The trailing sentinel keeps a directory name ending in a newline from
    # collapsing onto a sibling name.
    physical=$(CDPATH='' cd -P -- "${path}" 2>/dev/null && pwd -P && printf x) || return 1
    physical="${physical%x}"
    physical="${physical%$'\n'}"
    if [[ -z "${physical}" ]]; then
        return 1
    fi

    _GITHUB_MCP_PHYSICAL="${physical}"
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
# Derive the main worktree root of a linked worktree in a standard repository.
# Structure decides, not the worktree registry: a registry entry can be forged
# by a path with a newline, while the admin directory layout and its gitdir
# backlink cannot name a different worktree.
# Globals:
#   _GITHUB_MCP_MAIN_ROOT (set)
# Arguments:
#   $1 physical worktree root.
# Returns:
#   0 when a verified main root is set, 1 otherwise.
#######################################
_github_mcp_main_root() {
    local worktree_root="$1"

    _github_mcp_git_capture "${worktree_root}" rev-parse --git-dir --git-common-dir
    local dirs="${_GITHUB_MCP_OUT}"
    # The two values split on one newline; a newline inside a path is ambiguous.
    if [[ "${_GITHUB_MCP_STATUS}" != "0" ]] || [[ "${dirs}" != ?*$'\n'?* ]] || [[ "${dirs#*$'\n'}" == *$'\n'* ]]; then
        return 1
    fi
    local git_dir="${dirs%%$'\n'*}"
    local common_dir="${dirs#*$'\n'}"
    # Relative output is relative to the directory git ran in.
    if [[ "${git_dir}" != /* ]]; then
        git_dir="${worktree_root}/${git_dir}"
    fi
    if [[ "${common_dir}" != /* ]]; then
        common_dir="${worktree_root}/${common_dir}"
    fi
    _github_mcp_physical_dir "${git_dir}" || return 1
    git_dir="${_GITHUB_MCP_PHYSICAL}"
    _github_mcp_physical_dir "${common_dir}" || return 1
    common_dir="${_GITHUB_MCP_PHYSICAL}"

    # A common dir not named .git is a submodule or separate git dir, whose
    # parent is not a main checkout.
    local admin="${git_dir#"${common_dir}/worktrees/"}"
    if [[ "${admin}" == "${git_dir}" ]] || [[ "${admin}" == */* ]] || [[ "${common_dir##*/}" != ".git" ]]; then
        return 1
    fi

    # A copied .git file or a forged admin directory names a different
    # worktree than the one that owns it.
    local backlink=""
    { IFS= read -r backlink || [[ -n "${backlink}" ]]; } 2>/dev/null < "${git_dir}/gitdir" || return 1
    if [[ "${backlink}" != /* ]]; then
        backlink="${git_dir}/${backlink}"
    fi
    if [[ "${backlink##*/}" != ".git" ]]; then
        return 1
    fi
    _github_mcp_physical_dir "${backlink%/*}" || return 1
    if [[ "${_GITHUB_MCP_PHYSICAL}" != "${worktree_root}" ]]; then
        return 1
    fi

    _github_mcp_physical_dir "${common_dir%/*}" || return 1
    local main_root="${_GITHUB_MCP_PHYSICAL}"

    # The toplevel must be the main root itself: git fails it in a bare
    # repository and reports the configured tree under core.worktree. A second
    # output line is a superproject, because an old-form submodule keeps an
    # embedded .git directory that passes every layout check above.
    _github_mcp_git_capture "${main_root}" rev-parse --show-toplevel --show-superproject-working-tree
    local toplevel="${_GITHUB_MCP_OUT}"
    if [[ "${toplevel}" == *$'\n'* ]]; then
        return 1
    fi
    _github_mcp_physical_dir "${toplevel}" || return 1
    if [[ "${_GITHUB_MCP_PHYSICAL}" != "${main_root}" ]]; then
        return 1
    fi

    _GITHUB_MCP_MAIN_ROOT="${main_root}"
    return 0
}

#######################################
# Resolve the config file for an anchor directory, following linked worktrees.
#
# MCP_GH_TOOLING_CONFIG wins before any git call. Otherwise the anchor is
# canonicalized to its git worktree root and locations are searched in order:
# host directories from github_mcp_config_dirs, editor directories, then the
# root file. When the root has no config and is a linked worktree of a
# standard repository, the same search runs at the main worktree root.
#
# The main root is the parent of the common git directory, which must be named
# .git. The worktree qualifies only when its git directory is a direct child
# of <common>/worktrees and that directory's gitdir backlink names this
# worktree's .git file, so copied or forged .git files never inherit. The main
# root must be a non-bare work tree whose toplevel is itself and that is not a
# submodule checkout, so a core.worktree repository, a bare repository at
# <dir>/.git and an old-form submodule with an embedded .git directory get no
# fallback.
#
# Known limitations: a git safe.directory refusal is treated as git failure
# and searches the anchor itself without worktree fallback. Worktrees of
# submodules (modules directory) and of separate-git-dir checkouts have no
# fallback, but a separate git dir literally named .git (for example
# store/.git) is indistinguishable from a normal checkout. A newline in the
# git directory or main root path disables the fallback.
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
            # git output loses a trailing newline of the toplevel, so require
            # the anchor to sit under the resolved root.
            if _github_mcp_physical_dir "${toplevel}" && [[ "${physical_anchor}/" == "${_GITHUB_MCP_PHYSICAL%/}/"* ]]; then
                worktree_root="${_GITHUB_MCP_PHYSICAL}"
            fi
        fi
    fi

    local local_config=""
    if local_config=$(_github_mcp_find_config "${worktree_root}" "${host}" "${config_name}"); then
        printf '%s\n' "${local_config}"
        return 0
    fi

    if ! _github_mcp_main_root "${worktree_root}"; then
        return 1
    fi

    local main_config=""
    if main_config=$(_github_mcp_find_config "${_GITHUB_MCP_MAIN_ROOT}" "${host}" "${config_name}"); then
        printf '%s\n' "${main_config}"
        return 0
    fi
    return 1
}
