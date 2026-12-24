#!/usr/bin/env bats
# bats file_tags=github-mcp,review-validate
# Tests for the anchor validation helper and pr_review_validate read tool
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    log() { :; }
    GH_DEFAULT_REPO="shopware/shopware"
    GH_TOOLING_CONFIG_FILE=""
    MCP_CALL_TMPDIR="${BATS_TEST_TMPDIR}"
    export MCP_CALL_TMPDIR
    source "${GH_LIB_DIR}/common.sh"
    source "${GH_LIB_DIR}/pr_anchors.sh"
    source "${GH_LIB_DIR}/review_validate.sh"

    HEAD_SHA="0123456789abcdef0123456789abcdef01234567"
    GH_ARGS_FILE="${BATS_TEST_TMPDIR}/gh_args"
    : > "${GH_ARGS_FILE}"
    GH_STUB_HEAD_OUTPUT=""
    GH_STUB_HEAD_EXIT=0
    GH_STUB_FILES_OUTPUT=""
    GH_STUB_FILES_EXIT=0
    GH_STUB_PAGES_JSON='[[]]'
    GH_STUB_PAGES_MODE=""

    gh() {
        printf '%s\n' "$*" >> "${GH_ARGS_FILE}"
        if [[ "$*" == *"/pulls/"*" --jq .head.sha"* ]]; then
            if [[ -n "${GH_STUB_HEAD_OUTPUT}" ]]; then
                printf '%s\n' "${GH_STUB_HEAD_OUTPUT}"
            else
                printf '%s\n' "${HEAD_SHA}"
            fi
            return "${GH_STUB_HEAD_EXIT}"
        fi
        if [[ "$*" == *"/pulls/"*"/files?per_page=100&page="* ]]; then
            if [[ "${GH_STUB_FILES_EXIT}" -ne 0 ]]; then
                [[ -z "${GH_STUB_FILES_OUTPUT}" ]] || printf '%s\n' "${GH_STUB_FILES_OUTPUT}"
                return "${GH_STUB_FILES_EXIT}"
            fi
            if [[ -n "${GH_STUB_FILES_OUTPUT}" ]]; then
                printf '%s\n' "${GH_STUB_FILES_OUTPUT}"
                return 0
            fi
            local arg page=""
            for arg in "$@"; do
                [[ "${arg}" == *page=* ]] && page="${arg##*page=}"
            done
            if [[ "${GH_STUB_PAGES_MODE}" == "full30" ]]; then
                jq -nc --argjson p "${page}" \
                    '[range(1;101) | . as $i | {filename: ("f" + ($p | tostring) + "-" + ($i | tostring) + ".txt")}]'
                return 0
            fi
            jq -c --argjson p "${page}" '.[$p - 1] // []' <<< "${GH_STUB_PAGES_JSON}"
            return 0
        fi
        printf 'unexpected gh call: %s\n' "$*" >&2
        return 1
    }
}

validate_report() {
    local report
    _gh_pr_anchor_validate report "$1" "$2" "$3" || {
        printf '%s' "${report}"
        return 1
    }
    printf '%s' "${report}"
}

make_pages() {
    local filename="$1" patch="$2" extra="${3:-}"
    [[ -n "${extra}" ]] || extra='{}'
    jq -nc --arg filename "${filename}" --arg patch "${patch}" --argjson extra "${extra}" \
        '[ [ ({filename: $filename, patch: $patch} + $extra) ] ]'
}


patch_modified() {
    printf '%s' '@@ -1,4 +1,5 @@
 contextA
-oldB
+newC
 contextD
+newE
 contextF'
}

@test "modified patch maps added, removed, and context lines to the right sides" {
    # Fails when + and - numbering swaps, RIGHT context lines lose their side, or a wrong left-side line reads as valid.
    local pages comments
    pages=$(make_pages "src/app.php" "$(patch_modified)")
    comments='[{"path":"src/app.php","line":2},{"path":"src/app.php","line":2,"side":"LEFT"},{"path":"src/app.php","line":4},{"path":"src/app.php","line":5},{"path":"src/app.php","line":5,"side":"LEFT"},{"path":"src/app.php","line":99}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '
        .head_sha == "0123456789abcdef0123456789abcdef01234567"
        and .files_complete == true
        and ([.results[].status] == ["valid","valid","valid","valid","invalid","invalid"])
        and .results[0].side == "RIGHT"
        and .results[0].reason == null
        and .results[4].reason != null
    ' <<< "${output}"
    assert_success
}

@test "multi-line range checks both endpoints, ordering, and off-side start" {
    # Fails when start_line greater than line, or an off-side endpoint, is reported valid.
    local pages comments
    pages=$(make_pages "src/app.php" "$(patch_modified)")
    comments='[{"path":"src/app.php","line":5,"start_line":1,"side":"RIGHT","start_side":"RIGHT"},{"path":"src/app.php","line":2,"start_line":5,"side":"RIGHT","start_side":"RIGHT"},{"path":"src/app.php","line":5,"start_line":5,"side":"RIGHT","start_side":"LEFT"}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '([.results[].status] == ["valid","invalid","invalid"]) and .results[0].start_line == 1 and .results[0].start_side == "RIGHT"' <<< "${output}"
    assert_success
}

@test "multiple hunks restart old and new line counters from each header" {
    # Fails when a second hunk keeps the first hunk counters or lines outside its endpoints are accepted.
    local patch pages comments
    patch='@@ -1,2 +1,2 @@
 first
-second
+SECOND
@@ -10,2 +10,3 @@
 tenth
+inserted
 eleventh'
    pages=$(make_pages "src/app.php" "${patch}")
    comments='[{"path":"src/app.php","line":2},{"path":"src/app.php","line":10,"side":"LEFT"},{"path":"src/app.php","line":11},{"path":"src/app.php","line":12},{"path":"src/app.php","line":11,"side":"LEFT"},{"path":"src/app.php","line":2,"side":"LEFT"},{"path":"src/app.php","line":9}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '[.results[].status] == ["valid","valid","valid","valid","valid","valid","invalid"]' <<< "${output}"
    assert_success
}

@test "CRLF patches and no-newline markers keep line counts intact" {
    # Fails when a CRLF line is rejected as a hunk line or the no-newline marker consumes a line count.
    local patch pages comments
    patch=$'@@ -1,2 +1,2 @@\r\n first\r\n-second\r\n+SECOND\r\n\\ No newline at end of file'
    pages=$(make_pages "src/app.php" "${patch}")
    comments='[{"path":"src/app.php","line":2},{"path":"src/app.php","line":2,"side":"LEFT"},{"path":"src/app.php","line":1}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '[.results[].status] == ["valid","valid","valid"]' <<< "${output}"
    assert_success
}

@test "deleted files report only LEFT lines and renamed files use the current path" {
    # Fails when a deleted file accepts a RIGHT line or a renamed file lookup uses the old path.
    local pages comments
    pages=$(jq -nc '
        [[
            {filename: "deleted.txt", status: "removed", patch: "@@ -1,2 +0,0 @@\n-gone1\n-gone2"},
            {filename: "new.txt", previous_filename: "old.txt", status: "renamed", patch: "@@ -1 +1 @@\n-before\n+after"}
        ]]')
    comments='[{"path":"deleted.txt","line":2,"side":"LEFT"},{"path":"deleted.txt","line":2},{"path":"new.txt","line":1},{"path":"old.txt","line":1}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '([.results[].status] == ["valid","invalid","valid","invalid"])' <<< "${output}"
    assert_success
}

@test "missing patches and unparsable hunks report unknown" {
    # Fails when a binary or omitted patch becomes valid/invalid, or a bad hunk count at the end or before a later header is accepted.
    local pages comments
    pages=$(jq -nc '
        [[
            {filename: "binary.dat", status: "modified"},
            {filename: "bad-header.txt", patch: "not a patch"},
            {filename: "bad-counts.txt", patch: "@@ -1,3 +1,3 @@\n only\n"},
            {filename: "truncated.txt", patch: "@@ -1,3 +1,3 @@\n only\n@@ -10,1 +10,1 @@\n ten"}
        ]]')
    comments='[{"path":"binary.dat","line":1},{"path":"bad-header.txt","line":1},{"path":"bad-counts.txt","line":1},{"path":"truncated.txt","line":1}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '
        ([.results[].status] == ["unknown","unknown","unknown","unknown"])
        and .results[0].reason == "missing patch"
        and .results[1].reason == "unparsable patch"
        and .results[2].reason == "unparsable patch"
        and .results[3].reason == "unparsable patch"
    ' <<< "${output}"
    assert_success
}

@test "absent path is invalid on a complete list and unknown when files are incomplete" {
    # Fails when an incomplete file list reports an absent path as invalid or a complete list reports unknown.
    local complete incomplete comments
    complete=$(make_pages "present.txt" $'@@ -0,0 +1 @@\n+line')
    incomplete=$(jq -nc '[range(1;101) | . as $i | {filename: ("f" + ($i | tostring) + ".txt")}]' | jq -c '[ [.[] ] ]')
    comments='[{"path":"missing.txt","line":1}]'
    run validate_report "${HEAD_SHA}" "${complete}" "${comments}"
    assert_success
    run jq -e '.files_complete == true and .results[0].status == "invalid"' <<< "${output}"
    assert_success
    run validate_report "${HEAD_SHA}" "${incomplete}" "${comments}"
    assert_success
    run jq -e '.files_complete == false and .results[0].status == "unknown"' <<< "${output}"
    assert_success
}


@test "non-head commit_id reports unknown and head commit_id validates" {
    # Fails when a comment pinned to another commit is still validated against the PR head.
    local pages comments
    pages=$(make_pages "src/app.php" $'@@ -0,0 +1 @@\n+line')
    comments='[{"path":"src/app.php","line":1,"commit_id":"1111111111111111111111111111111111111111"},{"path":"src/app.php","line":1,"commit_id":"0123456789abcdef0123456789abcdef01234567"}]'
    run validate_report "${HEAD_SHA}" "${pages}" "${comments}"
    assert_success
    run jq -e '([.results[].status] == ["unknown","valid"])' <<< "${output}"
    assert_success
}

@test "pr_review_validate paginates past the first files page and reports results in order" {
    # Fails when file pagination stops on page 1, results reorder, or the second page is ignored.
    local pages comments
    pages=$(jq -nc --arg patch $'@@ -0,0 +1 @@\n+line' '
        [ [range(1;101) | . as $i | {filename: ("f-" + ($i | tostring) + ".txt")}],
          [{filename: "second.txt", patch: $patch}] ]')
    GH_STUB_PAGES_JSON="${pages}"
    comments='[{"path":"second.txt","line":1},{"path":"second.txt","line":2}]'
    run tool_pr_review_validate "$(jq -nc --argjson c "${comments}" '{number: 42, comments: $c}')"
    assert_success
    run jq -e '.files_complete == true and ([.results[].status] == ["valid","invalid"]) and .results[0].index == 0 and .results[1].index == 1' <<< "${output}"
    assert_success
    run grep -qF 'page=2' "${GH_ARGS_FILE}"
    assert_success
    run grep -qF 'page=3' "${GH_ARGS_FILE}"
    assert_failure
}

@test "pr_review_validate stops at the 3000-file page cap with unknown anchors" {
    # Fails when the files loop asks beyond 30 pages or calls a beyond-cap path invalid.
    GH_STUB_PAGES_MODE="full30"
    run tool_pr_review_validate '{"number": 42, "comments": [{"path": "beyond-cap.txt", "line": 1}]}'
    assert_success
    run jq -e '.files_complete == false and .results[0].status == "unknown"' <<< "${output}"
    assert_success
    run grep -qF 'page=30' "${GH_ARGS_FILE}"
    assert_success
    run grep -qF 'page=31' "${GH_ARGS_FILE}"
    assert_failure
}

@test "pr_review_validate returns invalid and unknown anchors as successful report data" {
    # Fails when an invalid or unknown anchor turns into a tool error instead of a report entry.
    local pages
    pages=$(jq -nc --arg patch $'@@ -0,0 +1 @@\n+line' '
        [[{filename: "app.php", patch: $patch}, {filename: "binary.dat"}]]')
    GH_STUB_PAGES_JSON="${pages}"
    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"app.php","line":2},{"path":"binary.dat","line":1}]}'
    assert_success
    run jq -e '([.results[].status] == ["invalid","unknown"])' <<< "${output}"
    assert_success
}

@test "pr_review_validate rejects malformed input before fetching" {
    # Fails when a missing number, missing comments, or missing repo reaches a gh call.
    GH_DEFAULT_REPO=""
    run tool_pr_review_validate '{}'
    assert_failure
    assert_output --partial "number is required"
    run tool_pr_review_validate '{"number": 42}'
    assert_failure
    assert_output --partial "comments must be an array"
    run tool_pr_review_validate '{"number": 42, "comments": []}'
    assert_failure
    assert_output --partial "repo is required"
    [[ ! -s "${GH_ARGS_FILE}" ]]
}

@test "pr_review_validate surfaces fetch and malformed response failures as tool errors" {
    # Fails when a failed head or files fetch or malformed files page is reported as a validation report.
    GH_STUB_HEAD_OUTPUT="gh: Not Found (HTTP 404)"
    GH_STUB_HEAD_EXIT=1
    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}]}'
    assert_failure
    assert_output --partial "failed to fetch pull request 42"
    run grep -qF '/files' "${GH_ARGS_FILE}"
    assert_failure

    : > "${GH_ARGS_FILE}"
    GH_STUB_HEAD_OUTPUT=""
    GH_STUB_HEAD_EXIT=0
    GH_STUB_FILES_OUTPUT="gh: Server Error"
    GH_STUB_FILES_EXIT=1
    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}]}'
    assert_failure
    assert_output --partial "failed to fetch files page 1"
    run grep -qF 'page=2' "${GH_ARGS_FILE}"
    assert_failure

    : > "${GH_ARGS_FILE}"
    GH_STUB_FILES_OUTPUT="not json"
    GH_STUB_FILES_EXIT=0
    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}]}'
    assert_failure
    assert_output --partial "malformed files page 1"
}

@test "pr_review_validate reports line 0 as an invalid anchor" {
    # Fails when line 0 is rejected as malformed input or reported valid.
    GH_STUB_PAGES_JSON=$(make_pages "src/app.php" $'@@ -0,0 +1 @@\n+line')
    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"src/app.php","line":0}]}'
    assert_success
    run jq -e '.results[0].status == "invalid"' <<< "${output}"
    assert_success
}

@test "pr_review_validate rejects a comment_id-only item before fetching" {
    # Fails when an update item without path and line is accepted as an anchor candidate.
    run tool_pr_review_validate '{"number": 42, "comments": [{"comment_id": "5019260782"}]}'
    assert_failure
    assert_output --partial "each item in comments requires a non-empty path"
    [[ ! -s "${GH_ARGS_FILE}" ]] || fail "Expected no gh call, got: $(cat "${GH_ARGS_FILE}")"
}

@test "pr_review_validate does not answer a malformed files page with fallback" {
    # Fails when a malformed files response applies fallback text as success.
    GH_STUB_FILES_OUTPUT="not json"

    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}], "fallback": "validation unavailable"}'
    assert_failure
    assert_output --partial "malformed files page 1"
    refute_output --partial "validation unavailable"
}

@test "pr_review_validate returns fallback and honors suppress_errors on a failed fetch" {
    # Fails when a failed fetch reports an error with fallback or prints error text with suppress_errors.
    GH_STUB_HEAD_OUTPUT="gh: Not Found (HTTP 404)"
    GH_STUB_HEAD_EXIT=1

    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}], "fallback": "validation unavailable"}'
    assert_success
    assert_output "validation unavailable"

    run tool_pr_review_validate '{"number": 42, "comments": [{"path":"a","line":1}], "suppress_errors": true}'
    assert_failure
    assert_output ""
}

@test "pr_review_validate returns a report for a files page larger than the argument size limit" {
    # Fails when an accumulated files page is passed to jq as a command argument: jq never runs and the tool fails with a missing head SHA.
    GH_STUB_FILES_OUTPUT=$(jq -cn '
        [range(1; 61) | . as $i | {
            filename: ("file-" + ($i | tostring) + ".txt"),
            patch: ("@@ -0,0 +1 @@\n+" + ("x" * 20000))
        }]
    ')

    run tool_pr_review_validate '{"number": 42, "comments": [{"path": "file-1.txt", "line": 1}]}'
    assert_success
    run jq -e '.files_complete == true and ([.results[].status] == ["valid"]) and .results[0].path == "file-1.txt"' <<< "${output}"
    assert_success
}

@test "pr_review_validate returns accumulated results larger than the argument size limit" {
    # Fails when accumulated per-comment results are passed to jq as a command argument: jq never runs and the report comes back empty.
    local args="${BATS_TEST_TMPDIR}/validate_args.json"
    jq -cn '[
        range(1; 13) | . as $i | {path: ("p" + ($i | tostring) + ("x" * 100000)), line: 1}
    ] | {number: 42, comments: .}' > "${args}"

    # Not through run: output carries the oversized paths.
    local report="${BATS_TEST_TMPDIR}/report.json"
    tool_pr_review_validate "$(cat "${args}")" > "${report}"

    run jq -c '[.files_complete, (.results | length), (.results | map(.status) | unique)]' "${report}"
    assert_output '[true,12,["invalid"]]'
}
