#!/bin/bash
# Test fixtures shared by the review read, draft, and thread suites.
# Load after test_helper/common_setup.

PENDING_PR_ID="PR_1"
PENDING_HEAD_OID="0123456789abcdef0123456789abcdef01234567"

threads_page() {
    jq -cn --argjson nodes "$1" --argjson has_next "$2" --arg cursor "$3" '
        {data:{repository:{pullRequest:{reviewThreads:{
            nodes:$nodes,
            pageInfo:{hasNextPage:$has_next, endCursor:($cursor | if . == "" then null else . end)}
        }}}}}
    '
}

pending_review_response() {
    local review_id="$1" body="$2" commit_oid="${3:-${PENDING_HEAD_OID}}"
    jq -cn --arg id "${review_id}" --arg body "${body}" \
        --arg commit_oid "${commit_oid}" \
        --arg pr_id "${PENDING_PR_ID}" --arg head_oid "${PENDING_HEAD_OID}" '
        {data:{repository:{pullRequest:{
            id:$pr_id, headRefOid:$head_oid,
            reviews:{nodes:[{
                id:"PRR_pending", fullDatabaseId:$id, state:"PENDING", body:$body,
                commit:{oid:$commit_oid},
                url:("https://github.com/O/R/pull/1#pullrequestreview-" + $id),
                author:{login:"me"}
            }]}
        }}}}
    '
}

pending_comment_json() {
    local id="$1" dbid="$2" line="$3" body="$4" start_line="${5:-null}"
    jq -cn --arg id "${id}" --arg dbid "${dbid}" --argjson line "${line}" \
        --arg body "${body}" --argjson start_line "${start_line}" '
        {id:$id, fullDatabaseId:$dbid, path:"notes.txt", line:$line,
         startLine:$start_line, originalLine:$line, originalStartLine:$start_line,
         body:$body, commit:{oid:"headsha"}, originalCommit:{oid:"origsha"},
         url:("https://github.com/O/R/pull/1#discussion_r" + $dbid),
         author:{login:"me"}, replyTo:null, state:"PENDING", outdated:false}
    '
}

pending_thread_json() {
    local thread_id="$1" comments_json="$2" line="${3:-8}" start_line="${4:-null}" start_side="${5:-}"
    jq -cn --arg id "${thread_id}" --argjson line "${line}" --argjson start_line "${start_line}" \
        --arg start_side "${start_side}" --argjson comments "${comments_json}" '
        {id:$id, path:"notes.txt", line:$line,
         startLine:($start_line // $line),
         originalLine:$line, originalStartLine:$start_line,
         diffSide:"RIGHT",
         startDiffSide:(if $start_side == "" then null else $start_side end),
         isResolved:false, isOutdated:false, resolvedBy:null, subjectType:"LINE",
         comments:{nodes:$comments, pageInfo:{hasNextPage:false, endCursor:"CEND"}}}
    '
}
