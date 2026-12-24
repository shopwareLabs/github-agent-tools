#!/usr/bin/env bats
# bats file_tags=github-mcp,review-snapshot
# Tests for the pr_review_snapshot read tool
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/review_fixtures'

# The stub answers each section's request from one file in STUB_DIR, named
# after the section.
# A <name>.exit file makes that request fail with the status it holds.
setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    MCP_CALL_TMPDIR="${BATS_TEST_TMPDIR}"
    export MCP_CALL_TMPDIR
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/graphql.sh"
    source "${GH_LIB_DIR}/review_json.sh"
    source "${GH_LIB_DIR}/threads.sh"
    source "${GH_LIB_DIR}/review_read.sh"
    source "${GH_LIB_DIR}/review_snapshot.sh"

    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    : > "${GH_ARGS_FILE}"
    STUB_DIR="${BATS_TEST_TMPDIR}/stub"
    mkdir -p "${STUB_DIR}"

    stub_response pull_request '{"number":42,"title":"Add snapshot","body":"b","state":"OPEN","author":{"login":"me"},"baseRefName":"main","headRefName":"topic","headRefOid":"0123456789abcdef0123456789abcdef01234567","url":"https://github.com/O/R/pull/42","isDraft":false,"mergeable":"MERGEABLE","labels":[{"name":"bug"}],"reviewDecision":"APPROVED","additions":3,"deletions":1,"changedFiles":1,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","closedAt":null,"mergedAt":null,"milestone":null}'
    stub_response issue_comments '[[{"id":101,"body":"conversation","user":{"login":"a"},"reactions":{"total_count":1}}]]'
    stub_response reviews '[[
        {"id":201,"node_id":"PRR_1","state":"APPROVED","body":"ship it","commit_id":"c1","html_url":"https://github.com/O/R/pull/42#pullrequestreview-201","user":{"login":"a"},"submitted_at":"2026-01-01T00:00:00Z"},
        {"id":202,"node_id":"PRR_2","state":"PENDING","body":"draft","commit_id":"c1","html_url":"https://github.com/O/R/pull/42#pullrequestreview-202","user":{"login":"me"}},
        {"id":203,"node_id":"PRR_3","state":"COMMENTED","body":"","commit_id":"c2","html_url":"https://github.com/O/R/pull/42#pullrequestreview-203","user":{"login":"b"}}
    ]]'
    stub_response pending_review "$(pending_review_response "6462632635" "pending body")"
    local thread
    thread=$(pending_thread_json "PRRT_1" "[$(pending_comment_json "PRRC_1" "11" 8 "thread body" 6)]" 8 6 "RIGHT" \
        | jq -c '.isResolved = true | .resolvedBy = {login: "octocat"}')
    stub_response threads "$(threads_page "[${thread}]" false "TEND")"
    stub_response commits '[[{"sha":"c1","commit":{"message":"one"}},{"sha":"c2","commit":{"message":"two"}}]]'
    stub_response files '[[{"filename":"notes.txt","status":"modified","patch":"@@ -1 +1 @@\n-a\n+b"}]]'

    gh() {
        printf '%s\n' "$*" >> "${GH_ARGS_FILE}"

        local key
        # shellcheck disable=SC2016  # literal GraphQL text, not a shell variable
        case "$*" in
            "pr view 42 "*) key=pull_request ;;
            *"/issues/42/comments?per_page=100 "*) key=issue_comments ;;
            *"/pulls/42/reviews?per_page=100 "*) key=reviews ;;
            *"/pulls/42/commits?per_page=100 "*) key=commits ;;
            *"/pulls/42/files?per_page=100 "*) key=files ;;
            *"reviews(states: [PENDING]"*) key=pending_review ;;
            *"reviewThreads(first: 100"*) key=threads ;;
            *)
                printf 'unexpected gh call: %s\n' "$*" >&2
                return 1
                ;;
        esac

        if [[ -f "${STUB_DIR}/${key}.exit" ]]; then
            printf '%s\n' "gh: Server Error (HTTP 500)" >&2
            cat "${STUB_DIR}/${key}"
            return "$(<"${STUB_DIR}/${key}.exit")"
        fi

        case "${key}" in
            pull_request)
                # Like gh, print only the fields named by --json.
                local arg previous="" fields=""
                for arg in "$@"; do
                    [[ "${previous}" == "--json" ]] && fields="${arg}"
                    previous="${arg}"
                done
                jq -c --arg fields "${fields}" '. as $pr | $fields | split(",") | map({(.): $pr[.]}) | add' \
                    "${STUB_DIR}/${key}"
                ;;
            issue_comments | reviews | commits | files)
                # Like gh, return every page only for --paginate --slurp.
                if [[ "$*" == *--paginate* && "$*" == *--slurp* ]]; then
                    cat "${STUB_DIR}/${key}"
                else
                    jq -c '.[0]' "${STUB_DIR}/${key}"
                fi
                ;;
            *) cat "${STUB_DIR}/${key}" ;;
        esac
    }
}

stub_response() {
    printf '%s\n' "$2" > "${STUB_DIR}/$1"
}

# Fail the request the way gh does on an HTTP error; $2 is what stdout carries.
stub_failure() {
    printf '%s' "${2:-}" > "${STUB_DIR}/$1"
    printf '1' > "${STUB_DIR}/$1.exit"
}

# Slurped pages of $1 list items, 100 per page.
item_pages() {
    jq -cn --argjson n "$1" '[range(0; $n; 100) as $start | [range($start; [$start + 100, $n] | min) | {id: .}]]'
}

# Arguments for one section, with any further members given as a JSON object.
section_args() {
    local extra="${2:-}"
    [[ -n "${extra}" ]] || extra='{}'
    jq -cn --arg section "$1" --argjson extra "${extra}" '{number: 42, sections: [$section]} + $extra'
}

@test "pr_review_snapshot returns every section when sections is omitted" {
    # Fails when a section is dropped, renamed, or reshaped, a pull_request field is not requested, or pending reviews stay in reviews.
    run tool_pr_review_snapshot '{"number": 42}'
    assert_success
    local snapshot="${output}"

    run jq -c 'keys' <<< "${snapshot}"
    assert_output '["commits","files","issue_comments","pending_review","pull_request","reviews","threads"]'

    run jq -c '.pull_request | keys' <<< "${snapshot}"
    assert_output '["additions","author","baseRefName","body","changedFiles","closedAt","createdAt","deletions","headRefName","headRefOid","isDraft","labels","mergeable","mergedAt","number","reviewDecision","state","title","updatedAt","url"]'

    run jq -e '.pull_request.number == 42 and .pull_request.headRefOid == "0123456789abcdef0123456789abcdef01234567"
        and .reviews == [
            {review_id:"201", id:"PRR_1", state:"APPROVED", body:"ship it", commit_id:"c1", url:"https://github.com/O/R/pull/42#pullrequestreview-201", author:"a"},
            {review_id:"203", id:"PRR_3", state:"COMMENTED", body:"", commit_id:"c2", url:"https://github.com/O/R/pull/42#pullrequestreview-203", author:"b"}
        ]
        and .pending_review == {review_id:"6462632635", id:"PRR_pending", state:"PENDING", body:"pending body", commit_id:"0123456789abcdef0123456789abcdef01234567", url:"https://github.com/O/R/pull/1#pullrequestreview-6462632635", author:"me"}
        and (.threads | map([.thread_id, .path, .line, .start_line, .side, .start_side, .is_resolved, .resolved_by])) == [["PRRT_1","notes.txt",8,6,"RIGHT","RIGHT",true,"octocat"]]
        and (.threads[0].comments | map([.comment_id, .body, .line, .start_line])) == [["11","thread body",8,6]]
        and .issue_comments == [{id:101, body:"conversation", user:{login:"a"}, reactions:{total_count:1}}]
        and .commits == [{sha:"c1", commit:{message:"one"}}, {sha:"c2", commit:{message:"two"}}]
        and .files == [{filename:"notes.txt", status:"modified", patch:"@@ -1 +1 @@\n-a\n+b"}]
    ' <<< "${snapshot}"
    assert_success
}

@test "pr_review_snapshot reports a null pending_review when the viewer has none" {
    # Fails when an absent pending review drops the key, becomes an empty object, or fails the call.
    stub_response pending_review '{"data":{"repository":{"pullRequest":{"id":"PR_1","headRefOid":"abc","reviews":{"nodes":[]}}}}}'

    run tool_pr_review_snapshot '{"number": 42, "sections": ["pending_review"]}'
    assert_success
    run jq -c '.' <<< "${output}"
    assert_output '{"pending_review":null}'
}

@test "pr_review_snapshot fetches and returns only the requested sections" {
    # Fails when an unrequested section is fetched or returned, or a requested one is skipped.
    run tool_pr_review_snapshot '{"number": 42, "sections": ["threads", "issue_comments"]}'
    assert_success
    run jq -c 'keys' <<< "${output}"
    assert_output '["issue_comments","threads"]'

    grep -qF "/issues/42/comments" "${GH_ARGS_FILE}" || fail "Expected the conversation comments request"
    grep -qF "reviewThreads(first: 100" "${GH_ARGS_FILE}" || fail "Expected the review threads query"
    run grep -c '' "${GH_ARGS_FILE}"
    assert_output "2"
}

@test "pr_review_snapshot returns an empty object without calling GitHub for an empty sections list" {
    # Fails when an empty list is treated like an omitted one.
    run tool_pr_review_snapshot '{"number": 42, "sections": []}'
    assert_success
    assert_output "{}"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}

_test_sections_rejected() {
    # Fails when an unknown or non-array sections value is skipped, fetched, or answered by fallback.
    run tool_pr_review_snapshot "{\"number\": 42, \"sections\": $1, \"fallback\": \"fallback text\"}"
    assert_failure
    assert_output --partial "Error: pr_review_snapshot: sections must be an array"
    refute_output --partial "fallback text"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}
bats_test_function --description "pr_review_snapshot rejects an unknown section name before fetching" -- _test_sections_rejected '["files","diff"]'
bats_test_function --description "pr_review_snapshot rejects a sections object before fetching" -- _test_sections_rejected '{}'

@test "pr_review_snapshot rejects malformed input before fetching" {
    # Fails when a missing or non-numeric number, a missing or malformed repository, or an invalid jq_filter reaches gh.
    GH_DEFAULT_REPO=""
    run tool_pr_review_snapshot '{}'
    assert_failure
    assert_output --partial "number is required for pr_review_snapshot"
    run tool_pr_review_snapshot '{"number": "abc", "repo": "shopware/shopware"}'
    assert_failure
    assert_output --partial "number must be a positive integer"
    run tool_pr_review_snapshot '{"number": 42}'
    assert_failure
    assert_output --partial "repo is required"
    run tool_pr_review_snapshot '{"number": 42, "owner": "shopware", "repo": "shop?per_page=1"}'
    assert_failure
    assert_output --partial "repo must be in 'owner/repo' format"
    run tool_pr_review_snapshot '{"number": 42, "repo": "shopware/shopware", "jq_filter": "("}'
    assert_failure
    assert_output --partial "Invalid jq_filter"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}

_test_repository_selected() {
    # Fails when the repository argument is ignored in favour of the configured default.
    run tool_pr_review_snapshot "{\"number\": 42, \"sections\": [\"pull_request\", \"issue_comments\", \"reviews\", \"pending_review\", \"threads\", \"commits\", \"files\"], $1}"
    assert_success
    grep -qF -- "--repo acme/widgets" "${GH_ARGS_FILE}" || fail "Expected gh pr view on acme/widgets"
    grep -qF "repos/acme/widgets/issues/42/comments" "${GH_ARGS_FILE}" || fail "Expected the issue comments request on acme/widgets"
    grep -qF "repos/acme/widgets/pulls/42/reviews" "${GH_ARGS_FILE}" || fail "Expected the reviews request on acme/widgets"
    grep -qF "repos/acme/widgets/pulls/42/commits" "${GH_ARGS_FILE}" || fail "Expected the commits request on acme/widgets"
    grep -qF "repos/acme/widgets/pulls/42/files" "${GH_ARGS_FILE}" || fail "Expected the files request on acme/widgets"
    grep -qF -- "-f owner=acme" "${GH_ARGS_FILE}" || fail "Expected the GraphQL owner variable on acme"
    grep -qF -- "-f name=widgets" "${GH_ARGS_FILE}" || fail "Expected the GraphQL name variable on widgets"
}
bats_test_function --description "pr_review_snapshot reads the repository given as repo" -- _test_repository_selected '"repo": "acme/widgets"'
bats_test_function --description "pr_review_snapshot reads the repository given as repository" -- _test_repository_selected '"repository": "acme/widgets"'
bats_test_function --description "pr_review_snapshot reads the repository given as owner and repo" -- _test_repository_selected '"owner": "acme", "repo": "widgets"'

_test_pages_merged() {
    # Fails when the list request stops at the first page or the pages are not flattened in order.
    stub_response "$1" '[
        [{"id":1,"state":"COMMENTED","user":{"login":"a"}}],
        [{"id":2,"state":"COMMENTED","user":{"login":"a"}}]
    ]'

    run tool_pr_review_snapshot "$(section_args "$1")"
    assert_success
    run jq -c --arg section "$1" '.[$section] | map(.review_id // .id | tostring)' <<< "${output}"
    assert_output '["1","2"]'
}
bats_test_function --description "pr_review_snapshot merges every page of issue_comments" -- _test_pages_merged issue_comments
bats_test_function --description "pr_review_snapshot merges every page of reviews" -- _test_pages_merged reviews
bats_test_function --description "pr_review_snapshot merges every page of commits" -- _test_pages_merged commits
bats_test_function --description "pr_review_snapshot merges every page of files" -- _test_pages_merged files

_test_malformed_response() {
    # Fails when a malformed response is returned as data or answered by fallback.
    stub_response "$1" "$2"

    run tool_pr_review_snapshot "$(section_args "$1" '{"fallback": "fallback text", "suppress_errors": true}')"
    assert_failure
    assert_output --partial "Error: pr_review_snapshot: unexpected response from GitHub"
    refute_output --partial "fallback text"
}
bats_test_function --description "pr_review_snapshot fails on a list page that is not an array" -- _test_malformed_response issue_comments '[{}]'
bats_test_function --description "pr_review_snapshot fails on a list item that is not an object" -- _test_malformed_response commits '[["c1"]]'
bats_test_function --description "pr_review_snapshot fails on a list response that is not an array of pages" -- _test_malformed_response files '{}'
bats_test_function --description "pr_review_snapshot fails when gh pr view prints nothing" -- _test_malformed_response pull_request ''

_test_command_failure() {
    # Fails when a failed gh command of this section ignores fallback or suppress_errors, or succeeds without them.
    stub_failure "$1"

    run tool_pr_review_snapshot "$(section_args "$1")"
    assert_failure
    assert_output --partial "Error: pr_review_snapshot: "
    assert_output --partial "gh: Server Error (HTTP 500)"

    run tool_pr_review_snapshot "$(section_args "$1" '{"fallback": "snapshot unavailable"}')"
    assert_success
    assert_output "snapshot unavailable"

    run tool_pr_review_snapshot "$(section_args "$1" '{"suppress_errors": true}')"
    assert_failure
    assert_output ""
}
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed pull_request read" -- _test_command_failure pull_request
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed issue_comments read" -- _test_command_failure issue_comments
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed reviews read" -- _test_command_failure reviews
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed pending_review read" -- _test_command_failure pending_review
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed threads read" -- _test_command_failure threads
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed commits read" -- _test_command_failure commits
bats_test_function --description "pr_review_snapshot applies fallback and suppress_errors to a failed files read" -- _test_command_failure files

_test_graphql_errors() {
    # Fails when a GraphQL errors payload, which gh reports with exit 1, is answered by fallback or hidden.
    stub_failure "$1" '{"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a PullRequest"}]}'

    run tool_pr_review_snapshot "$(section_args "$1" '{"fallback": "fallback text", "suppress_errors": true}')"
    assert_failure
    assert_output --partial "NOT_FOUND"
    refute_output --partial "fallback text"
}
bats_test_function --description "pr_review_snapshot fails on GraphQL errors from the pending_review lookup" -- _test_graphql_errors pending_review
bats_test_function --description "pr_review_snapshot fails on GraphQL errors from the threads query" -- _test_graphql_errors threads

@test "pr_review_snapshot fails on a malformed threads page even with fallback" {
    # Fails when a malformed thread page is returned as an empty list or answered by fallback.
    stub_response threads '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":null,"pageInfo":{"hasNextPage":false}}}}}}'

    run tool_pr_review_snapshot '{"number": 42, "sections": ["threads"], "fallback": "fallback text", "suppress_errors": true}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for review threads page 1"
    refute_output --partial "fallback text"
}

@test "pr_review_snapshot fails when a review cannot be normalized" {
    # Fails when the normalizer's failure is ignored and the failing index is returned as the reviews list.
    stub_response reviews '[[{"id":1,"state":"APPROVED","user":"ghost"}]]'

    run tool_pr_review_snapshot '{"number": 42, "sections": ["reviews"], "fallback": "fallback text"}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for review 0 of pull request 42"
    refute_output --partial "fallback text"
}

@test "pr_review_snapshot fails when a review thread cannot be normalized" {
    # Fails when the normalizer's failure is ignored and the failing index is returned as the threads list.
    local thread
    thread=$(pending_thread_json "PRRT_1" "[]" | jq -c '.resolvedBy = "ghost"')
    stub_response threads "$(threads_page "[${thread}]" false "TEND")"

    run tool_pr_review_snapshot '{"number": 42, "sections": ["threads"], "fallback": "fallback text"}'
    assert_failure
    assert_output --partial "unexpected response from GitHub for review thread 0 of pull request 42"
    refute_output --partial "fallback text"
}

_test_list_complete() {
    # Fails when the limit is applied too early and rejects a list GitHub returned in full.
    stub_response "$1" "$(item_pages "$2")"

    run tool_pr_review_snapshot "$(section_args "$1")"
    assert_success
    run jq --arg section "$1" '.[$section] | length' <<< "${output}"
    assert_output "$2"
}
bats_test_function --description "pr_review_snapshot returns 249 commits" -- _test_list_complete commits 249
bats_test_function --description "pr_review_snapshot returns 30 pages of files when the last page is short" -- _test_list_complete files 2999

_test_list_limit() {
    # Fails when a list GitHub may have cut off is returned, or the limit is answered by fallback or hidden.
    stub_response "$1" "$(item_pages "$2")"

    run tool_pr_review_snapshot "$(section_args "$1" '{"fallback": "fallback text", "suppress_errors": true}')"
    assert_failure
    assert_output --partial "$3 limit"
    refute_output --partial "fallback text"
}
bats_test_function --description "pr_review_snapshot fails at 250 commits" -- _test_list_limit commits 250 "250-commit"
bats_test_function --description "pr_review_snapshot fails above 250 commits" -- _test_list_limit commits 251 "250-commit"
bats_test_function --description "pr_review_snapshot fails when the 30th files page is full" -- _test_list_limit files 3000 "30-page"
bats_test_function --description "pr_review_snapshot fails when files need more than 30 pages" -- _test_list_limit files 3001 "30-page"

@test "pr_review_snapshot returns no partial object when a later section fails" {
    # Fails when the sections already fetched are printed, or a failed section is left out of a successful result.
    stub_failure files

    run tool_pr_review_snapshot '{"number": 42}'
    assert_failure
    assert_output "Error: pr_review_snapshot: failed to fetch files of pull request 42: gh: Server Error (HTTP 500)"
    grep -qF "reviewThreads(first: 100" "${GH_ARGS_FILE}" || fail "Expected earlier sections to have been fetched"
}

@test "pr_review_snapshot applies jq_filter to the assembled object" {
    # Fails when jq_filter is ignored or applied to each section instead of the whole object.
    run tool_pr_review_snapshot '{"number": 42, "jq_filter": "[.pull_request.number, (.files | map(.filename)), (.reviews | length)]"}'
    assert_success
    run jq -c '.' <<< "${output}"
    assert_output '[42,["notes.txt"],2]'
}
