#!/usr/bin/env bash
# Endpoint rules that block the api_read and api MCP tools when a dedicated tool
# exists, shared by the check-api-tools.sh hook and the MCP servers.

source "$(dirname "${BASH_SOURCE[0]}")/config-file.sh"

#######################################
# Report whether the config turns on endpoint blocking for one API tool.
# Blocking needs the tool's flag set to true (block_api_tool_write for the
# write server's api, block_api_tool_read for the read server's api_read) and
# enforce_mcp_tools not set to false. An absent config blocks nothing.
# Arguments:
#   $1 config file path.
#   $2 true for the write server's api, false for the read server's api_read.
# Returns:
#   0 when blocking is on, 1 when blocking is off, 2 when the config cannot
#   be read or is not valid JSON.
#######################################
github_mcp_api_tool_blocking() {
    local config_file="$1"
    local is_write="$2"
    local filter='if .enforce_mcp_tools == false then "false" elif .block_api_tool_read == true then "true" else "false" end'
    if [[ "${is_write}" == "true" ]]; then
        filter='if .enforce_mcp_tools == false then "false" elif .block_api_tool_write == true then "true" else "false" end'
    fi

    local enabled
    if ! enabled=$(github_mcp_config_value "${config_file}" "${filter}" "false"); then
        return 2
    fi
    [[ "${enabled}" == "true" ]]
}

#######################################
# The HTTP method an api call uses. An omitted method is POST on the write
# server's api when the call carries a body, and GET otherwise.
# Arguments:
#   $1 the method argument, empty when omitted.
#   $2 true when the call sets a non-empty body.
#   $3 true for the write server's api, false for the read server's api_read.
# Outputs:
#   The method.
#######################################
github_mcp_api_effective_method() {
    local method="$1"
    local has_body="$2"
    local is_write="$3"
    if [[ -z "${method}" ]]; then
        method="GET"
        [[ "${has_body}" == "true" && "${is_write}" == "true" ]] && method="POST"
    fi
    printf '%s\n' "${method}"
}

#######################################
# Whether an api call carries a request body. A body counts when it is a
# non-empty string or an object.
# Arguments:
#   $1 the call's arguments JSON.
# Outputs:
#   true or false.
#######################################
github_mcp_api_has_body() {
    jq -r '(.body // "") != ""' <<<"$1"
}

#######################################
# The GraphQL query in an api call's body, or empty when the call has none.
# A string body is parsed as JSON; an invalid string yields an empty query.
# Arguments:
#   $1 the call's arguments JSON.
# Outputs:
#   The query string.
#######################################
github_mcp_api_graphql_query() {
    jq -r '
        (.body // "")
        | if type == "string" then (fromjson? // {}) else . end
        | if type == "object" and (.query | type) == "string" then .query else "" end
    ' <<<"$1"
}

# Whether text matches an extended regular expression. A here-string rather
# than a pipe: under pipefail, grep -q closing the pipe early could fail the
# writer and turn a match into a miss.
_github_mcp_api_matches() {
    grep -qE "$2" <<<"$1"
}

# Print one API rule as the server-qualified tool line and its description.
# Arguments:
#   $1 server-qualified prefix
#   $2 tool name, or a list joined by " or "
#   $3 description
_github_mcp_api_rule_line() {
    local prefix="$1"
    local tools="$2"
    local description="$3"
    local qualified="${tools// or / or ${prefix}}"
    printf '%s%s\n%s\n' "${prefix}" "${qualified}" "${description}"
}

#######################################
# Find the dedicated write tool for a GraphQL mutation. Matches only mutation
# operations whose root field has a dedicated write tool; queries and
# mutations without one stay allowed.
# Arguments:
#   $1 GraphQL query string.
# Outputs:
#   On a match, the tool to use on the first line and what to use it with on
#   the second.
# Returns:
#   0 on a match, 1 when no rule matches.
#######################################
_github_mcp_api_graphql_rule() {
    local query="$1"
    [[ -n "${query}" ]] || return 1
    _github_mcp_api_matches "${query}" '(^|[^A-Za-z0-9_$])mutation([^A-Za-z0-9_$]|$)' || return 1

    local pattern tool description
    while IFS=: read -r pattern tool description; do
        if _github_mcp_api_matches "${query}" "(^|[^A-Za-z0-9_\$])(${pattern})[[:space:]]*\("; then
            _github_mcp_api_rule_line "mcp__gh-tooling-write__" "${tool}" "${description}"
            return 0
        fi
    done <<'RULES'
createIssue:issue_create:Use issue_create with title, body, labels, and assignees.
updateIssue:issue_edit:Use issue_edit for title, body, labels, and assignees.
closeIssue:issue_close:Use issue_close with number and optional reason.
reopenIssue:issue_reopen:Use issue_reopen with number.
addComment:issue_comment or pr_comment:Use issue_comment for issues or pr_comment for pull requests with number and body.
updateIssueIssueType|updateIssueType:issue_type_set:Use issue_type_set with number and type.
(set|update|clear)IssueFieldValues?:issue_field_set:Use issue_field_set with number and a values object keyed by field name.
createPullRequest:pr_create:Use pr_create with title, body, labels, assignees, and reviewers.
updatePullRequest:pr_edit:Use pr_edit for title, body, base, labels, and assignees.
markPullRequestReadyForReview:pr_ready:Use pr_ready with number.
mergePullRequest:pr_merge:Use pr_merge with number and method (merge/squash/rebase).
closePullRequest:pr_close:Use pr_close with number.
reopenPullRequest:pr_reopen:Use pr_reopen with number.
addPullRequestReview:pr_review_draft:Use pr_review_draft without an event to create or update a pending review draft, or pr_review_submit with an event to submit a review.
addPullRequestReviewThread:pr_review_draft:Use pr_review_draft with number, review_id, and new comments to add threads to a pending review.
submitPullRequestReview:pr_review_submit:Use pr_review_submit with number, review_id, event, and body to submit a pending review.
deletePullRequestReview:pr_review_delete:Use pr_review_delete with number and review_id to delete a pending review.
deletePullRequestReviewComment:pr_review_draft:Use pr_review_draft with number, review_id, comments, and delete_missing true to delete pending draft comments not named by comment_id.
addPullRequestReviewComment:pr_review_submit or pr_review_reply:Use pr_review_submit for new inline review comments or pr_review_reply for thread replies.
addPullRequestReviewThreadReply:pr_review_reply:Use pr_review_reply with number, comment_id or thread_id, and body.
resolveReviewThread|unresolveReviewThread:pr_thread_set_resolved:Use pr_thread_set_resolved with thread_id and resolved.
updateIssueComment|updatePullRequestReview|updatePullRequestReviewComment:comment_edit:Use comment_edit with the comment's url and the new body.
addLabelsToLabelable:label_add:Use label_add with number, type, and labels.
removeLabelsFromLabelable:label_remove:Use label_remove with number, type, and labels.
addAssigneesToAssignable:assignee_add:Use assignee_add with number, type, and assignees.
removeAssigneesFromAssignable:assignee_remove:Use assignee_remove with number, type, and assignees.
addSubIssue:sub_issue_add:Use sub_issue_add with issue_number and sub_issue_number.
removeSubIssue:sub_issue_remove:Use sub_issue_remove with issue_number and sub_issue_number.
addProjectV2ItemById:project_item_add:Use project_item_add with number, type, and project.
RULES
    return 1
}

#######################################
# Find the dedicated tool that replaces an API call. The first matching rule
# wins. Read rules apply to GET on either server; write rules apply only to the
# write server's api.
# Arguments:
#   $1 HTTP method.
#   $2 endpoint, as passed to the tool.
#   $3 true for the write server's api, false for the read server's api_read.
#   $4 GraphQL query from the call's body, empty when the call has none.
# Outputs:
#   On a match, the tool to use on the first line and what to use it with on
#   the second.
# Returns:
#   0 on a match, 1 when no rule matches.
#######################################
github_mcp_api_tool_rule() {
    local method="$1"
    local endpoint="$2"
    local is_write="$3"
    local query="${4:-}"
    # The endpoint without its query string or fragment. Every rule matches
    # this, never the raw endpoint: text inside a query must not match a route,
    # and gh drops a fragment before sending, so a fragment must not escape one.
    local endpoint_path="${endpoint%%[?#]*}"

    # Read rules. Only GET: POST/PATCH/PUT/DELETE to these paths are writes and
    # handled by the write rules below (e.g. POST pulls/N/reviews is
    # pr_review_draft or pr_review_submit, not pr_reviews).
    if [[ "${method}" == "GET" ]]; then
        # PR data. A single review and its comments have the normalized review read.
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/comments/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_comments" "Use pr_comments with number and optional jq_filter."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_reviews" "Use pr_reviews with number and optional jq_filter."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/[0-9]+/comments/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_review_view" "Use pr_review_view with number and review_id to read the review and its comments."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_review_view" "Use pr_review_view with number and review_id."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/files/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_files" "Use pr_files with number and optional jq_filter."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/commits/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_commits" "Use pr_commits with number and optional jq_filter."
            return 0
        fi

        # Job data — logs before the bare job ID
        if _github_mcp_api_matches "${endpoint_path}" 'actions/jobs/[0-9]+/logs/?$'; then
            printf '%s\n' "mcp__gh-tooling__job_logs" "Use job_logs with job_id and optional max_lines."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'actions/jobs/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling__job_view" "Use job_view with job_id and optional jq_filter."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" 'check-runs/[0-9]+/annotations/?$'; then
            printf '%s\n' "mcp__gh-tooling__job_annotations" "Use job_annotations with check_run_id and optional jq_filter."
            return 0
        fi

        # Commit PR associations
        if _github_mcp_api_matches "${endpoint_path}" 'commits/[0-9a-fA-F]+/pulls/?$'; then
            printf '%s\n' "mcp__gh-tooling__commit_pulls" "Use commit_pulls with sha."
            return 0
        fi

        # Repo browsing
        if _github_mcp_api_matches "${endpoint_path}" '(^|/)git/trees/'; then
            printf '%s\n' "mcp__gh-tooling__repo_tree" "Use repo_tree with owner, repo, ref, and optional recursive parameter."
            return 0
        fi
        if _github_mcp_api_matches "${endpoint_path}" '(^|/)contents/'; then
            printf '%s\n' "mcp__gh-tooling__repo_tree or mcp__gh-tooling__repo_file" "Use repo_tree for directory listings or repo_file for file content."
            return 0
        fi

        # Labels
        if _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/labels/?$'; then
            printf '%s\n' "mcp__gh-tooling__label_list" "Use label_list with optional repo and filter parameters."
            return 0
        fi

        # One issue. search/code stays allowed: search_code sends its search as
        # one exact phrase, so separate keywords, OR/NOT, and path: have no
        # other route.
        if _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/issues/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling__issue_view" "Use issue_view with number and optional repo, fields, and jq_filter. For a pull request number, use pr_view. issue_view does not return closed_by, author_association, or the lock state; those are not available while this block is on."
            return 0
        fi

        # Issue field values on one issue
        if _github_mcp_api_matches "${endpoint_path}" 'issues/[0-9]+/issue-field-values/?$'; then
            printf '%s\n' "mcp__gh-tooling__issue_view" "Use issue_view with number and with_field_values true. It returns the issue's type and field values keyed by field name."
            return 0
        fi

        # Organization issue types and issue fields
        if _github_mcp_api_matches "${endpoint_path}" 'orgs/[^/]+/issue-(types|fields)/?$'; then
            printf '%s\n' "mcp__gh-tooling__issue_schema" "Use issue_schema with optional org and type/field name filters. It returns both collections in one call."
            return 0
        fi

        # Conversation comments of an issue or a pull request share one endpoint.
        if _github_mcp_api_matches "${endpoint_path}" 'issues/[0-9]+/comments/?$'; then
            printf '%s\n' "mcp__gh-tooling__pr_review_snapshot or mcp__gh-tooling__issue_view" "For a pull request use pr_review_snapshot with number and sections [\"issue_comments\"]; for an issue use issue_view with number and fields \"comments\"."
            return 0
        fi
    fi

    # Write rules (POST/PATCH/PUT/DELETE with dedicated write tools), for the
    # write server's api only.
    if [[ "${is_write}" == "true" ]]; then
        # GraphQL mutations whose root field has a dedicated write tool.
        if _github_mcp_api_matches "${endpoint_path}" '^(/)?graphql/?$' \
            && _github_mcp_api_graphql_rule "${query}"; then
            return 0
        fi

        # Create PR
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'repos/[^/]+/[^/]+/pulls/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_create" "Use pr_create with title, body, labels, assignees, and reviewers."
            return 0
        fi

        # Merge PR
        if [[ "${method}" == "PUT" ]] && _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/merge/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_merge" "Use pr_merge with number and method (merge/squash/rebase)."
            return 0
        fi

        # Create issue
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'repos/[^/]+/[^/]+/issues/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__issue_create" "Use issue_create with title, body, labels, and assignees."
            return 0
        fi

        # Issue/PR comments (POST)
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'issues/[0-9]+/comments/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__issue_comment" "Use issue_comment with number and body."
            return 0
        fi

        # Issue field values (POST/PUT/DELETE; a GET is handled by the read rules)
        if [[ "${method}" != "GET" ]] && _github_mcp_api_matches "${endpoint_path}" 'issues/[0-9]+/issue-field-values(/|$)'; then
            printf '%s\n' "mcp__gh-tooling-write__issue_field_set" "Use issue_field_set with number and a values object keyed by field name. It replaces the issue's whole set of field values."
            return 0
        fi

        # Issue metadata, including the issue type (PATCH)
        if [[ "${method}" == "PATCH" ]] && _github_mcp_api_matches "${endpoint_path}" 'repos/[^/]+/[^/]+/issues/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__issue_edit or mcp__gh-tooling-write__issue_type_set" "Use issue_edit for title, body, labels, and assignees, issue_type_set for the issue type, or issue_close/issue_reopen for state."
            return 0
        fi

        # PR metadata (PATCH)
        if [[ "${method}" == "PATCH" ]] && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/pulls/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_edit or mcp__gh-tooling-write__pr_close or mcp__gh-tooling-write__pr_reopen" "Use pr_edit for title, body, base, labels, and assignees, pr_close or pr_reopen for state."
            return 0
        fi

        # Issue/PR labels
        if [[ "${method}" == "POST" || "${method}" == "PUT" || "${method}" == "DELETE" ]] \
            && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/issues/[0-9]+/labels(/|$)'; then
            if [[ "${method}" == "DELETE" ]]; then
                printf '%s\n' "mcp__gh-tooling-write__label_remove" "Use label_remove with number, type, and labels."
            else
                printf '%s\n' "mcp__gh-tooling-write__label_add" "Use label_add with number, type, and labels."
            fi
            return 0
        fi

        # Issue/PR assignees
        if [[ "${method}" == "POST" || "${method}" == "DELETE" ]] \
            && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/issues/[0-9]+/assignees(/|$)'; then
            if [[ "${method}" == "DELETE" ]]; then
                printf '%s\n' "mcp__gh-tooling-write__assignee_remove" "Use assignee_remove with number, type, and assignees."
            else
                printf '%s\n' "mcp__gh-tooling-write__assignee_add" "Use assignee_add with number, type, and assignees."
            fi
            return 0
        fi

        # Sub-issues
        if [[ "${method}" == "POST" || "${method}" == "DELETE" ]] \
            && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/issues/[0-9]+/sub_issues?(/|$)'; then
            if [[ "${method}" == "DELETE" ]]; then
                printf '%s\n' "mcp__gh-tooling-write__sub_issue_remove" "Use sub_issue_remove with issue_number and sub_issue_number."
            else
                printf '%s\n' "mcp__gh-tooling-write__sub_issue_add" "Use sub_issue_add with issue_number and sub_issue_number."
            fi
            return 0
        fi

        # Edit an existing comment: issue/PR conversation comment, inline
        # review comment, review body. The anchored comment URL is the tool's
        # input.
        if [[ "${method}" == "PATCH" ]] && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/issues/comments/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__comment_edit" "Use comment_edit with the comment's url and the new body. Take the url from the comment's own url field in issue_view or pr_view with fields=comments, or from the one issue_comment or pr_comment returned."
            return 0
        fi
        if [[ "${method}" == "PATCH" ]] && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/pulls/comments/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__comment_edit" "Use comment_edit with the inline comment's url (the html_url from pr_comments, or the one pr_review_reply returned) and the new body."
            return 0
        fi
        if [[ "${method}" == "PUT" ]] && _github_mcp_api_matches "${endpoint_path}" '(^|/)repos/[^/]+/[^/]+/pulls/[0-9]+/reviews/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__comment_edit" "Use comment_edit with the review's html_url (from pr_reviews, ending in #pullrequestreview-ID) and the new body."
            return 0
        fi

        # PR review comment thread replies (POST)
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/comments/[0-9]+/replies/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_review_reply" "Use pr_review_reply with number, comment_id, and body."
            return 0
        fi

        # PR reviews (POST) — creating a draft, submitting a review, and pending events
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/[0-9]+/events/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_review_submit" "Use pr_review_submit with number, review_id, event, and body to submit a pending review."
            return 0
        fi
        if [[ "${method}" == "DELETE" ]] && _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/[0-9]+/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_review_delete" "Use pr_review_delete with number and review_id to delete a pending review."
            return 0
        fi
        if [[ "${method}" == "POST" ]] && _github_mcp_api_matches "${endpoint_path}" 'pulls/[0-9]+/reviews/?$'; then
            printf '%s\n' "mcp__gh-tooling-write__pr_review_draft or mcp__gh-tooling-write__pr_review_submit" "Use pr_review_draft to create a pending review draft, or pr_review_submit to submit a review with an event."
            return 0
        fi
    fi

    return 1
}
