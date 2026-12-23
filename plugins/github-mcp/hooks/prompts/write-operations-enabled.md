## Write (gh-tooling-write)
PRs: pr_create, pr_edit, pr_ready, pr_merge, pr_close, pr_reopen
Reviews: pr_review_submit, pr_review_draft, pr_review_delete, pr_comment, pr_review_reply, pr_thread_set_resolved, comment_edit (replaces the body of one existing issue or PR conversation comment, inline review comment, or review summary, found by its url; another author's comment needs allow_other_author: true)
Inline review comments: submit them with pr_review_submit and its comments[] parameter. Never hand copyable review comments to the user to paste.
Issues: issue_create, issue_edit, issue_close, issue_reopen, issue_comment
Issue type and fields: issue_type_set, issue_field_set (issue_field_set replaces the issue's whole set of field values; read them first with issue_view and with_field_values true)
Labels: label_add, label_remove
Assignees: assignee_add, assignee_remove
Sub-issues: sub_issue_add, sub_issue_remove
Projects: project_item_add, project_status_set
Escape hatch (last resort): api (all HTTP methods). Use only when no dedicated write tool covers your endpoint — not as a fallback when a dedicated tool returns an error.
