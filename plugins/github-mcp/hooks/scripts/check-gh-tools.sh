#!/usr/bin/env bash
# Dev Tooling MCP Enforcer (GitHub CLI)
# =========================================================
# Blocks common gh CLI bash commands in favor of gh-tooling MCP tools.
# Controlled by two fields in .mcp-gh-tooling.json:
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
load_mcp_config "gh-tooling" || exit 2

# Explicit == true check mirrors jq boolean handling in common.sh; opt-in, defaults false.
BLOCK_API_COMMANDS="false"
if [[ -n "${CONFIG_FILE:-}" && -f "$CONFIG_FILE" ]]; then
    api_block_value=$(github_mcp_config_value "$CONFIG_FILE" 'if .block_api_commands == true then "true" else "false" end' "false") || exit 2
    BLOCK_API_COMMANDS="$api_block_value"
fi

# ============================================================================
# PR operations - Use mcp__gh-tooling__pr_*
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+view(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__pr_view" \
        "Use pr_view with number, repo (or repository/owner+repo), and optional fields or comments parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+diff(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__pr_diff" \
        "Use pr_diff with number, repo (or repository/owner+repo), and optional file (single-file filter) or name_only parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+list(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__pr_list" \
        "Use pr_list with repo (or repository/owner+repo), author, state, search, head, and limit parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+checks(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__pr_checks" \
        "Use pr_checks with number and repo (or repository/owner+repo) to view CI check status for a PR."
fi

# ============================================================================
# Issue operations - Use mcp__gh-tooling__issue_*
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+view(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__issue_view" \
        "Use issue_view with number, repo (or repository/owner+repo), and optional fields or with_comments parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+list(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__issue_list" \
        "Use issue_list with repo (or repository/owner+repo), search, state, label, and limit parameters."
fi

# ============================================================================
# Actions/CI run operations - Use mcp__gh-tooling__run_*
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+run\s+view(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__run_view or mcp__gh-tooling__run_logs" \
        "Use run_view for status summary or run_logs (with failed_only and max_lines) for log output."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+run\s+list(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__run_list" \
        "Use run_list with branch, workflow, status, event, user, created, commit, and limit parameters."
fi

# ============================================================================
# Search operations - Use mcp__gh-tooling__search*
# Specific patterns checked before generic catch-all since block_tool exits.
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+search\s+code(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__search_code" \
        "Use search_code with search, repo, language, extension, filename, and limit parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+search\s+repos(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__search_repos" \
        "Use search_repos with search, owner, topic, language, stars, and sort parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+search\s+commits(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__search_commits" \
        "Use search_commits with search, repo, author, author_date, and sort parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+search(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__search" \
        "Use search with search, type (issues/prs), repo, state, and limit parameters."
fi

# ============================================================================
# PR write operations - Use mcp__gh-tooling-write__pr_*
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+create(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_create" \
        "Use pr_create with title, body, labels, assignees, reviewers, and draft parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+edit(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_edit" \
        "Use pr_edit with number, title, body, labels, and assignees parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+ready(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_ready" \
        "Use pr_ready with number parameter."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+merge(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_merge" \
        "Use pr_merge with number, method (merge/squash/rebase), and delete_branch parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+close(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_close" \
        "Use pr_close with number and optional comment parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+reopen(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_reopen" \
        "Use pr_reopen with number parameter."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+review(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_review_submit" \
        "Use pr_review_submit with number, event (approve/request_changes/comment), body, and optional comments[] for inline review comments."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+pr\s+comment(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__pr_comment" \
        "Use pr_comment with number and body parameters. To edit an existing comment (gh pr comment --edit-last), use comment_edit with the comment's url and the new body."
fi

# ============================================================================
# Issue write operations - Use mcp__gh-tooling-write__issue_*
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+create(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__issue_create" \
        "Use issue_create with title, body, labels, and assignees parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+edit(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__issue_edit" \
        "Use issue_edit with number, title, body, labels, and assignees parameters, or issue_type_set to change the issue type."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+close(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__issue_close" \
        "Use issue_close with number, reason, and comment parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+reopen(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__issue_reopen" \
        "Use issue_reopen with number parameter."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+issue\s+comment(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__issue_comment" \
        "Use issue_comment with number and body parameters. To edit an existing comment (gh issue comment --edit-last), use comment_edit with the comment's url and the new body."
fi

# ============================================================================
# Label operations - Use mcp__gh-tooling__label_list
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+label\s+list(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__label_list" \
        "Use label_list with optional repo and filter parameters."
fi

# ============================================================================
# Project operations - Use mcp__gh-tooling__project_* or write tools
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+project\s+item-edit(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__project_status_set" \
        "Use project_status_set with number, type, project name, and status name."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+project\s+item-add(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling-write__project_item_add" \
        "Use project_item_add with number, type, and project name."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+project\s+(view|field-list)(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__project_view" \
        "Use project_view with number and optional owner parameters."
fi

if grep -qE '(^|;|&&|\|)\s*gh\s+project\s+list(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__project_list" \
        "Use project_list with optional owner parameter."
fi

# ============================================================================
# Release operations - Use mcp__gh-tooling__release_list
# ============================================================================

if grep -qE '(^|;|&&|\|)\s*gh\s+release\s+(list|view)(\s|$)' <<< "$COMMAND"; then
    block_tool "mcp__gh-tooling__release_list" \
        "Use release_list with repo (or repos[] for batch), constraint (major/minor pin), include_prereleases, limit, resolve_sha, and fields parameters."
fi

# ============================================================================
# gh api endpoint blocking (opt-in via block_api_commands: true)
# Only blocks endpoints that have a dedicated gh-tooling MCP tool.
# More-specific paths (e.g. /logs) are checked before less-specific ones.
# Other gh api calls (runs, issues, search, etc.) are NOT blocked here.
# ============================================================================

if [[ "$BLOCK_API_COMMANDS" == "true" ]]; then

    # Editing an existing comment or review body → comment_edit. Checked before
    # the reads below, so PUT .../pulls/N/reviews/ID does not land on pr_reviews.
    # The method flag may come before or after the endpoint.
    if grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/(issues|pulls)/comments/[0-9]+([^0-9/]|$)' <<< "$COMMAND" \
        && grep -qE '(-X|--method)(\s+|=)?PATCH([^A-Za-z]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling-write__comment_edit" \
            "Use comment_edit with the comment's url and the new body."
    fi

    if grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/[0-9]+([^0-9/]|$)' <<< "$COMMAND" \
        && grep -qE '(-X|--method)(\s+|=)?PUT([^A-Za-z]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling-write__comment_edit" \
            "Use comment_edit with the review's url and the new body."
    fi

    # Read-route rules apply only to GET calls. -X/--method GET is explicit;
    # without a method, -f/-F/--field/--raw-field/--input makes gh send POST,
    # so a read tool suggestion would be wrong.
    READ_API_CALL="false"
    if grep -qE '(-X|--method)(\s+|=)?GET([^A-Za-z]|$)' <<< "$COMMAND"; then
        READ_API_CALL="true"
    elif ! grep -qE '(-X|--method)(\s+|=)?(POST|PATCH|PUT|DELETE|HEAD|OPTIONS|TRACE|CONNECT)([^A-Za-z]|$)' <<< "$COMMAND" \
        && ! grep -qE '(^|[[:space:]])(-f|-F|--field|--raw-field|--input)([[:space:]]|=|$)' <<< "$COMMAND"; then
        READ_API_CALL="true"
    fi

    # PR read routes → their read tools. Patterns require READ_API_CALL, so
    # write methods, a single review, and a review's own comments pass.
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/comments/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__pr_comments" \
            "Use pr_comments with number and optional jq_filter or paginate parameters."
    fi

    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/reviews/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__pr_reviews" \
            "Use pr_reviews with number and optional jq_filter."
    fi

    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/files/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__pr_files" \
            "Use pr_files with number and optional jq_filter."
    fi

    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/pulls/[0-9]+/commits/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__pr_commits" \
            "Use pr_commits with number and optional jq_filter."
    fi

    # Job raw logs — check before bare job ID to avoid false match → job_logs
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/actions/jobs/[0-9]+/logs/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__job_logs" \
            "Use job_logs with job_id and optional max_lines."
    fi

    # Job details (bare job ID, no /logs suffix) → job_view
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/actions/jobs/[0-9]+/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__job_view" \
            "Use job_view with job_id and optional jq_filter."
    fi

    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/check-runs/[0-9]+/annotations/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__job_annotations" \
            "Use job_annotations with check_run_id and optional jq_filter."
    fi

    # Commit PR associations → commit_pulls
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/commits/[0-9a-fA-F]+/pulls/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__commit_pulls" \
            "Use commit_pulls with sha to list PRs associated with a pushed commit."
    fi

    # Releases (latest, by-tag, or list) → release_list
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/releases(/latest|/tags/[^/[:space:]]+)?/?([^A-Za-z0-9_/]|$)' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__release_list" \
            "Use release_list with repo (or repos[] for batch), constraint, include_prereleases, limit, resolve_sha, and fields parameters."
    fi

    # Repository tree (Git Trees API) → repo_tree
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/git/trees/' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__repo_tree" \
            "Use repo_tree with owner, repo, ref, and optional recursive parameter."
    fi

    # Repository contents → repo_tree or repo_file
    if [[ "$READ_API_CALL" == "true" ]] && grep -qE 'gh\s+api\s.*repos/[^/[:space:]]+/[^/[:space:]]+/contents/' <<< "$COMMAND"; then
        block_tool "mcp__gh-tooling__repo_tree or mcp__gh-tooling__repo_file" \
            "Use repo_tree for directory listings or repo_file to fetch a single file."
    fi

fi

exit 0
