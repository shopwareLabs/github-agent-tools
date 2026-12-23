#!/usr/bin/env bash
# Normalized review and thread JSON for gh-tooling MCP servers
# Normalized identifiers are strings; database IDs exceed 32 bits.

# jq projection onto the one normalized review comment shape; each source
# adapter maps its own fields onto these keys first.
_GH_NORMALIZED_COMMENT_JQ='def normalized_comment: {comment_id: .comment_id, id: .id, path: .path, line: .line, start_line: .start_line, original_line: .original_line, original_start_line: .original_start_line, side: .side, start_side: .start_side, body: .body, commit_id: .commit_id, original_commit_id: .original_commit_id, url: .url, author: .author, in_reply_to_id: .in_reply_to_id, state: .state, outdated: .outdated};'

#######################################
# Read one REST pull request review object on stdin and write the normalized
# JSON on stdout.
# Outputs:
#   The normalized review JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_rest_review() {
    jq -c '{
        review_id: (if .id == null then null else (.id | tostring) end),
        id: (.node_id // null),
        state: (.state // null),
        body: (.body // null),
        commit_id: (.commit_id // null),
        url: (.html_url // null),
        author: (.user.login // null)
    }'
}

#######################################
# Read one GraphQL PullRequestReview node on stdin and write the normalized
# JSON on stdout.
# Outputs:
#   The normalized review JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_graphql_review() {
    jq -c '{
        review_id: (if .fullDatabaseId == null then null else (.fullDatabaseId | tostring) end),
        id: (.id // null),
        state: (.state // null),
        body: (.body // null),
        commit_id: (.commit.oid // null),
        url: (.url // null),
        author: (.author.login // null)
    }'
}

#######################################
# Normalize one REST pull request review comment. Read the comment object on
# stdin and write the normalized JSON on stdout. Use the PR-wide comments
# endpoint; the review-scoped endpoint returns null anchors.
# Outputs:
#   The normalized comment JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_rest_review_comment() {
    jq -c "${_GH_NORMALIZED_COMMENT_JQ}"'
        {
            comment_id: (if .id == null then null else (.id | tostring) end),
            id: (.node_id // null),
            path: (.path // null),
            line: (.line // null),
            start_line: (.start_line // null),
            original_line: (.original_line // null),
            original_start_line: (.original_start_line // null),
            side: (.side // null),
            start_side: (.start_side // null),
            body: (.body // null),
            commit_id: (.commit_id // null),
            original_commit_id: (.original_commit_id // null),
            url: (.html_url // null),
            author: (.user.login // null),
            in_reply_to_id: (if .in_reply_to_id == null then null else (.in_reply_to_id | tostring) end),
            state: null,
            outdated: null
        }
        | normalized_comment
    '
}

#######################################
# Normalize one GraphQL PullRequestReviewThread node, including its first
# page of comments. Read the thread node on stdin and write the normalized
# JSON on stdout. A single-line thread reports startLine equal to line; the
# normalized start_line and start_side are null then. A comment's start_side
# is null when its start_line is null.
# Outputs:
#   The normalized thread JSON on stdout.
# Returns:
#   0 on success; jq's nonzero status when stdin is not valid JSON.
#######################################
_gh_normalize_graphql_review_thread() {
    jq -c "${_GH_NORMALIZED_COMMENT_JQ}"'
        . as $thread
        | ($thread.startLine != null and $thread.startLine != $thread.line) as $has_start
        | {
            thread_id: ($thread.id // null),
            path: ($thread.path // null),
            line: ($thread.line // null),
            start_line: (if $has_start then $thread.startLine else null end),
            original_line: ($thread.originalLine // null),
            original_start_line: ($thread.originalStartLine // null),
            side: ($thread.diffSide // null),
            start_side: (if $has_start then ($thread.startDiffSide // null) else null end),
            is_resolved: $thread.isResolved,
            is_outdated: $thread.isOutdated,
            resolved_by: ($thread.resolvedBy.login // null),
            subject_type: ($thread.subjectType // null),
            comments: [
                $thread.comments.nodes[]
                | {
                    comment_id: (if .fullDatabaseId == null then null else (.fullDatabaseId | tostring) end),
                    id: (.id // null),
                    path: (.path // null),
                    line: (.line // null),
                    start_line: (.startLine // null),
                    original_line: (.originalLine // null),
                    original_start_line: (.originalStartLine // null),
                    side: ($thread.diffSide // null),
                    start_side: (if .startLine != null then ($thread.startDiffSide // null) else null end),
                    body: (.body // null),
                    commit_id: (.commit.oid // null),
                    original_commit_id: (.originalCommit.oid // null),
                    url: (.url // null),
                    author: (.author.login // null),
                    in_reply_to_id: (if .replyTo == null or .replyTo.fullDatabaseId == null then null else (.replyTo.fullDatabaseId | tostring) end),
                    state: (.state // null),
                    outdated: .outdated
                }
                | normalized_comment
            ]
        }
    '
}
