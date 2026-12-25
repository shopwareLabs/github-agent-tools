#!/usr/bin/env bash
# Dev Tooling MCP Enforcer (GitHub CLI)
# =========================================================
# Blocks common gh CLI bash commands in favor of gh-tooling MCP tools.
# Controlled by these fields in .mcp-gh-tooling.json:
#   enforce_mcp_tools: true (default) - blocks high-level gh subcommands
#   block_api_commands: true (opt-in)  - additionally blocks 'gh api' calls for
#                                        endpoints covered by dedicated MCP tools
#
# Exit codes:
#   0 - Command allowed
#   2 - Command blocked (message shown to the agent)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

parse_hook_input
# shellcheck disable=SC2310  # load_mcp_config returns its status explicitly
load_mcp_config "gh-tooling" || exit 2

# Explicit == true check mirrors jq boolean handling in common.sh; opt-in, defaults false.
BLOCK_API_COMMANDS="false"
if [[ -n "${CONFIG_FILE:-}" && -f "${CONFIG_FILE}" ]]; then
    api_block_value=$(github_mcp_config_value "${CONFIG_FILE}" 'if .block_api_commands == true then "true" else "false" end' "false") || exit 2
    BLOCK_API_COMMANDS="${api_block_value}"
fi

source "${SCRIPT_DIR}/lib/shell-commands.sh"
# shellcheck disable=SC2310  # shell_commands_parse returns parse status
if ! shell_commands_parse "${COMMAND}"; then
    printf '%s\n' 'gh-tooling: Could not parse the Bash command within the parser budget. Split it into smaller commands and retry.' >&2
    exit 2
fi

# Per gh command found: its first word index, word count, and its first and
# second argument ("" when absent).
GH_STARTS=()
GH_COUNTS=()
GH_GROUPS=()
GH_ACTIONS=()

#######################################
# Index the gh commands among the parsed commands.
# Globals:
#   SHELL_CMD_* (read); GH_STARTS, GH_COUNTS, GH_GROUPS, GH_ACTIONS (set)
#######################################
gh_collect() {
    local i=0 n=0 start count
    while ((i < ${#SHELL_CMD_START[@]})); do
        start=${SHELL_CMD_START[i]} count=${SHELL_CMD_COUNT[i]}
        i=$((i + 1))
        if [[ ${SHELL_CMD_WORDS[start]} != gh ]]; then
            continue
        fi
        GH_STARTS[n]=${start}
        GH_COUNTS[n]=${count}
        GH_GROUPS[n]=""
        GH_ACTIONS[n]=""
        if ((count > 1)); then
            GH_GROUPS[n]=${SHELL_CMD_WORDS[start + 1]}
        fi
        if ((count > 2)); then
            GH_ACTIONS[n]=${SHELL_CMD_WORDS[start + 2]}
        fi
        n=$((n + 1))
    done
    return 0
}

gh_collect

#######################################
# Test whether the command line runs gh <group> [<action>].
# Arguments:
#   $1 subcommand group, e.g. pr.
#   $@ after $1: accepted actions, e.g. view; none accepts any action.
# Returns:
#   0 when one of its commands matches, 1 otherwise.
#######################################
gh_command() {
    local group=$1 i=0 action
    shift
    while ((i < ${#GH_GROUPS[@]})); do
        if [[ ${GH_GROUPS[i]} == "${group}" ]]; then
            if (($# == 0)); then
                return 0
            fi
            for action in "$@"; do
                if [[ ${GH_ACTIONS[i]} == "${action}" ]]; then
                    return 0
                fi
            done
        fi
        i=$((i + 1))
    done
    return 1
}

# Per gh api command: positional endpoint, explicit method, and body flag presence.
GH_API_ENDPOINTS=()
GH_API_METHODS=()
GH_API_BODIES=()

#######################################
# Collect the first positional endpoint and the options that affect the method.
# Globals:
#   GH_*, SHELL_CMD_WORDS (read); GH_API_ENDPOINTS, GH_API_METHODS, GH_API_BODIES (set)
#######################################
gh_api_collect() {
    local i=0 j end group arg flag value endpoint method body
    while ((i < ${#GH_GROUPS[@]})); do
        j=$((GH_STARTS[i] + 2))
        end=$((GH_STARTS[i] + GH_COUNTS[i]))
        group=${GH_GROUPS[i]}
        i=$((i + 1))
        if [[ ${group} != api ]]; then
            continue
        fi
        endpoint="" method="" body=0
        while ((j < end)); do
            arg=${SHELL_CMD_WORDS[j]}
            j=$((j + 1))
            case ${arg} in
                --)
                    if [[ -z ${endpoint} ]] && ((j < end)); then
                        endpoint=${SHELL_CMD_WORDS[j]}
                    fi
                    break
                    ;;
                --*)
                    flag=${arg%%=*}
                    value=${arg#"${flag}"}
                    ;;
                -?*)
                    arg=${arg#-}
                    # Skip leading -i flags so -iX consumes a method, not an endpoint.
                    while [[ ${arg} == i* && ${arg} != i=* ]]; do
                        arg=${arg#i}
                    done
                    flag=${arg:0:1}
                    value=${arg:1}
                    ;;
                *)
                    if [[ -z ${endpoint} ]]; then
                        endpoint=${arg}
                    fi
                    continue
                    ;;
            esac
            case ${flag} in
                X | H | q | t | p | f | F | --method | --header | --jq | --template | --preview | --raw-field | --field | --input | --hostname | --cache)
                    if [[ -n ${value} ]]; then
                        value=${value#=}
                    elif ((j < end)); then
                        value=${SHELL_CMD_WORDS[j]}
                        j=$((j + 1))
                    fi
                    ;;
                *) continue ;;
            esac
            case ${flag} in
                X | --method) method=${value} ;;
                f | F | --raw-field | --field | --input) body=1 ;;
                *) ;;
            esac
        done
        GH_API_ENDPOINTS[${#GH_API_ENDPOINTS[@]}]=${endpoint}
        GH_API_METHODS[${#GH_API_METHODS[@]}]=${method}
        GH_API_BODIES[${#GH_API_BODIES[@]}]=${body}
    done
    return 0
}

#######################################
# Match a gh api endpoint and explicit method.
# Arguments:
#   $1 extended regular expression for the positional endpoint.
#   $2 HTTP method given with -X/--method.
#######################################
gh_api_command() {
    local i=0
    while ((i < ${#GH_API_ENDPOINTS[@]})); do
        if [[ ${GH_API_ENDPOINTS[i]} =~ $1 && ${GH_API_METHODS[i]} == "$2" ]]; then
            return 0
        fi
        i=$((i + 1))
    done
    return 1
}

#######################################
# Match a gh api endpoint with an explicit or inferred GET method.
# Arguments:
#   $1 extended regular expression for the positional endpoint.
#######################################
gh_api_read() {
    local i=0
    while ((i < ${#GH_API_ENDPOINTS[@]})); do
        if [[ ${GH_API_ENDPOINTS[i]} =~ $1 ]]; then
            case ${GH_API_METHODS[i]} in
                GET) return 0 ;;
                POST | PATCH | PUT | DELETE | HEAD | OPTIONS | TRACE | CONNECT) ;;
                *)
                    if [[ ${GH_API_BODIES[i]} == 0 ]]; then
                        return 0
                    fi
                    ;;
            esac
        fi
        i=$((i + 1))
    done
    return 1
}

# ============================================================================
# PR operations - Use mcp__gh-tooling__pr_*
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr view; then
    block_tool "mcp__gh-tooling__pr_view" \
        "Use pr_view with number, repo (or repository/owner+repo), and optional fields or comments parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr diff; then
    block_tool "mcp__gh-tooling__pr_diff" \
        "Use pr_diff with number, repo (or repository/owner+repo), and optional file (single-file filter) or name_only parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr list; then
    block_tool "mcp__gh-tooling__pr_list" \
        "Use pr_list with repo (or repository/owner+repo), author, state, search, head, and limit parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr checks; then
    block_tool "mcp__gh-tooling__pr_checks" \
        "Use pr_checks with number and repo (or repository/owner+repo) to view CI check status for a PR."
fi

# ============================================================================
# Issue operations - Use mcp__gh-tooling__issue_*
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue view; then
    block_tool "mcp__gh-tooling__issue_view" \
        "Use issue_view with number, repo (or repository/owner+repo), and optional fields or with_comments parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue list; then
    block_tool "mcp__gh-tooling__issue_list" \
        "Use issue_list with repo (or repository/owner+repo), search, state, label, and limit parameters."
fi

# ============================================================================
# Actions/CI run operations - Use mcp__gh-tooling__run_*
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command run view; then
    block_tool "mcp__gh-tooling__run_view or mcp__gh-tooling__run_logs" \
        "Use run_view for status summary or run_logs (with failed_only and max_lines) for log output."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command run list; then
    block_tool "mcp__gh-tooling__run_list" \
        "Use run_list with branch, workflow, status, event, user, created, commit, and limit parameters."
fi

# ============================================================================
# Search operations - Use mcp__gh-tooling__search*
# Specific patterns checked before generic catch-all since block_tool exits.
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command search code; then
    block_tool "mcp__gh-tooling__search_code" \
        "Use search_code with search, repo, language, extension, filename, and limit parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command search repos; then
    block_tool "mcp__gh-tooling__search_repos" \
        "Use search_repos with search, owner, topic, language, stars, and sort parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command search commits; then
    block_tool "mcp__gh-tooling__search_commits" \
        "Use search_commits with search, repo, author, author_date, and sort parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command search; then
    block_tool "mcp__gh-tooling__search" \
        "Use search with search, type (issues/prs), repo, state, and limit parameters."
fi

# ============================================================================
# PR write operations - Use mcp__gh-tooling-write__pr_*
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr create; then
    block_tool "mcp__gh-tooling-write__pr_create" \
        "Use pr_create with title, body, labels, assignees, reviewers, and draft parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr edit; then
    block_tool "mcp__gh-tooling-write__pr_edit" \
        "Use pr_edit with number, title, body, labels, and assignees parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr ready; then
    block_tool "mcp__gh-tooling-write__pr_ready" \
        "Use pr_ready with number parameter."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr merge; then
    block_tool "mcp__gh-tooling-write__pr_merge" \
        "Use pr_merge with number, method (merge/squash/rebase), and delete_branch parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr close; then
    block_tool "mcp__gh-tooling-write__pr_close" \
        "Use pr_close with number and optional comment parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr reopen; then
    block_tool "mcp__gh-tooling-write__pr_reopen" \
        "Use pr_reopen with number parameter."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr review; then
    block_tool "mcp__gh-tooling-write__pr_review_submit" \
        "Use pr_review_submit with number, event (approve/request_changes/comment), body, and optional comments[] for inline review comments."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command pr comment; then
    block_tool "mcp__gh-tooling-write__pr_comment" \
        "Use pr_comment with number and body parameters. To edit an existing comment (gh pr comment --edit-last), use comment_edit with the comment's url and the new body."
fi

# ============================================================================
# Issue write operations - Use mcp__gh-tooling-write__issue_*
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue create; then
    block_tool "mcp__gh-tooling-write__issue_create" \
        "Use issue_create with title, body, labels, and assignees parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue edit; then
    block_tool "mcp__gh-tooling-write__issue_edit" \
        "Use issue_edit with number, title, body, labels, and assignees parameters, or issue_type_set to change the issue type."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue close; then
    block_tool "mcp__gh-tooling-write__issue_close" \
        "Use issue_close with number, reason, and comment parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue reopen; then
    block_tool "mcp__gh-tooling-write__issue_reopen" \
        "Use issue_reopen with number parameter."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command issue comment; then
    block_tool "mcp__gh-tooling-write__issue_comment" \
        "Use issue_comment with number and body parameters. To edit an existing comment (gh issue comment --edit-last), use comment_edit with the comment's url and the new body."
fi

# ============================================================================
# Label operations - Use mcp__gh-tooling__label_list
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command label list; then
    block_tool "mcp__gh-tooling__label_list" \
        "Use label_list with optional repo and filter parameters."
fi

# ============================================================================
# Project operations - Use mcp__gh-tooling__project_* or write tools
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command project item-edit; then
    block_tool "mcp__gh-tooling-write__project_status_set" \
        "Use project_status_set with number, type, project name, and status name."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command project item-add; then
    block_tool "mcp__gh-tooling-write__project_item_add" \
        "Use project_item_add with number, type, and project name."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command project view field-list; then
    block_tool "mcp__gh-tooling__project_view" \
        "Use project_view with number and optional owner parameters."
fi

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command project list; then
    block_tool "mcp__gh-tooling__project_list" \
        "Use project_list with optional owner parameter."
fi

# ============================================================================
# Release operations - Use mcp__gh-tooling__release_list
# ============================================================================

# shellcheck disable=SC2310  # gh_command returns match status
if gh_command release list view; then
    block_tool "mcp__gh-tooling__release_list" \
        "Use release_list with repo (or repos[] for batch), constraint (major/minor pin), include_prereleases, limit, resolve_sha, and fields parameters."
fi

# ============================================================================
# gh api endpoint blocking (opt-in via block_api_commands: true)
# Only blocks endpoints that have a dedicated gh-tooling MCP tool.
# More-specific paths (e.g. /logs) are checked before less-specific ones.
# Other gh api calls (runs, issues, search, etc.) are NOT blocked here.
# ============================================================================

if [[ "${BLOCK_API_COMMANDS}" == "true" ]]; then
    gh_api_collect

    # Editing an existing comment or review body → comment_edit. Checked before
    # the reads below, so PUT .../pulls/N/reviews/ID does not land on pr_reviews.
    # The method flag may come before or after the endpoint.
    # shellcheck disable=SC2310  # gh_api_command returns match status
    if gh_api_command 'repos/[^/[:space:]]+/[^/[:space:]]+/(issues|pulls)/comments/[0-9]+([^0-9/]|$)' PATCH; then
        block_tool "mcp__gh-tooling-write__comment_edit" \
            "Use comment_edit with the comment's url and the new body."
    fi

    # shellcheck disable=SC2310  # gh_api_command returns match status
    if gh_api_command 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/[0-9]+([^0-9/]|$)' PUT; then
        block_tool "mcp__gh-tooling-write__comment_edit" \
            "Use comment_edit with the review's url and the new body."
    fi

    # PR read routes → their read tools. gh_api_read matches GET calls only, so
    # write methods pass.
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/comments/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_comments" \
            "Use pr_comments with number and optional jq_filter or paginate parameters."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_reviews" \
            "Use pr_reviews with number and optional jq_filter."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/[0-9]+/comments/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_review_view" \
            "Use pr_review_view with number and review_id to read the review and its comments."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/[0-9]+/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_review_view" \
            "Use pr_review_view with number and review_id."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/files/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_files" \
            "Use pr_files with number and optional jq_filter."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/commits/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_commits" \
            "Use pr_commits with number and optional jq_filter."
    fi

    # Conversation comments of an issue or a pull request share one endpoint.
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/issues/[0-9]+/comments/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__pr_review_snapshot or mcp__gh-tooling__issue_view" \
            "For a pull request use pr_review_snapshot with number and sections [\"issue_comments\"]; for an issue use issue_view with number and fields \"comments\"."
    fi

    # Job raw logs — check before bare job ID to avoid false match → job_logs
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/actions/jobs/[0-9]+/logs/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__job_logs" \
            "Use job_logs with job_id and optional max_lines."
    fi

    # Job details (bare job ID, no /logs suffix) → job_view
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/actions/jobs/[0-9]+/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__job_view" \
            "Use job_view with job_id and optional jq_filter."
    fi

    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/check-runs/[0-9]+/annotations/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__job_annotations" \
            "Use job_annotations with check_run_id and optional jq_filter."
    fi

    # Commit PR associations → commit_pulls
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/commits/[0-9a-fA-F]+/pulls/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__commit_pulls" \
            "Use commit_pulls with sha to list PRs associated with a pushed commit."
    fi

    # Releases (latest, by-tag, or list) → release_list
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/releases(/latest|/tags/[^/[:space:]]+)?/?([^A-Za-z0-9_/]|$)'; then
        block_tool "mcp__gh-tooling__release_list" \
            "Use release_list with repo (or repos[] for batch), constraint, include_prereleases, limit, resolve_sha, and fields parameters."
    fi

    # Repository tree (Git Trees API) → repo_tree
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/git/trees/'; then
        block_tool "mcp__gh-tooling__repo_tree" \
            "Use repo_tree with owner, repo, ref, and optional recursive parameter."
    fi

    # Repository contents → repo_tree or repo_file
    # shellcheck disable=SC2310  # gh_api_read returns match status
    if gh_api_read 'repos/[^/[:space:]]+/[^/[:space:]]+/contents/'; then
        block_tool "mcp__gh-tooling__repo_tree or mcp__gh-tooling__repo_file" \
            "Use repo_tree for directory listings or repo_file to fetch a single file."
    fi

fi

exit 0
