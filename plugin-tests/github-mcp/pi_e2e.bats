#!/usr/bin/env bats
# bats file_tags=github-mcp,pi,e2e
# Drives the real pi binary against the installed package with a scripted model
# (fixtures/pi/driver.ts) and a stubbed gh (fixtures/pi/gh-stub.sh), offline.
# setup_file installs each package variant, runs pi once per scenario, and keeps
# the outputs; every test asserts over those outputs.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

PI_BIN="${REPO_ROOT}/node_modules/.bin/pi"
FIXTURES_DIR="${BATS_TEST_DIRNAME}/fixtures/pi"
REPO_SLUG="shopwareLabs/github-agent-tools"
FILES_ENDPOINT="repos/${REPO_SLUG}/pulls/8/files"

# Resolves the GNU `timeout` binary this suite bounds each pi run with.
# Stock macOS ships neither name under PATH's `timeout`; Homebrew's coreutils
# provides it as `gtimeout`. Fails the suite outright rather than skipping.
resolve_timeout_bin() {
    if command -v timeout >/dev/null 2>&1; then
        command -v timeout
    elif command -v gtimeout >/dev/null 2>&1; then
        command -v gtimeout
    else
        printf 'pi_e2e.bats: no "timeout" or "gtimeout" on PATH. Install GNU coreutils (e.g. "brew install coreutils").\n' >&2
        return 1
    fi
}

# Reproduces offline what `pi install git:…` runs: a clone, then npm install in it.
# The cloned repository is a one-commit snapshot of the working tree (tracked and
# non-ignored untracked files that exist on disk, modes and symlinks kept), so the
# layout ships uncommitted changes exactly as the next commit would.
install_git_layout() {
    local source="${BATS_FILE_TMPDIR}/git-source" layout="${BATS_FILE_TMPDIR}/git-layout"
    local listed="${BATS_FILE_TMPDIR}/git-source-listed" present="${BATS_FILE_TMPDIR}/git-source-present"
    local path
    git -C "${REPO_ROOT}" ls-files -z --cached --others --exclude-standard >"${listed}"
    while IFS= read -r -d '' path; do
        if [[ -e "${REPO_ROOT}/${path}" || -L "${REPO_ROOT}/${path}" ]]; then
            printf '%s\0' "${path}"
        fi
    done <"${listed}" >"${present}"
    mkdir -p "${source}"
    tar -C "${REPO_ROOT}" --null -T "${present}" -cf "${BATS_FILE_TMPDIR}/git-source.tar"
    tar -C "${source}" -xf "${BATS_FILE_TMPDIR}/git-source.tar"
    git -C "${source}" init --quiet
    git -C "${source}" add --all --force
    git -C "${source}" -c user.name=pi-e2e -c user.email=pi-e2e@localhost -c commit.gpgsign=false \
        commit --quiet --no-verify -m "working tree snapshot"
    git clone --quiet "${source}" "${layout}"
    (cd "${layout}" && npm install --omit=dev --legacy-peer-deps --offline --no-audit --no-fund)
    git -C "${layout}" status --porcelain >"${BATS_FILE_TMPDIR}/git-layout-status"
}

# Reproduces offline what `pi install npm:…` runs: npm install of the tarball under a prefix.
install_npm_layout() {
    local pack_dir="${BATS_FILE_TMPDIR}/npm-pack" prefix="${BATS_FILE_TMPDIR}/npm-prefix" tarball
    mkdir -p "${pack_dir}" "${prefix}"
    tarball=$(cd "${REPO_ROOT}" && npm pack --json --pack-destination "${pack_dir}" | jq -er '.[0].filename')
    npm install "${pack_dir}/${tarball}" --prefix "${prefix}" --legacy-peer-deps --offline --no-audit --no-fund
}

# Runs pi once for a scenario against a package variant; outputs land in
# ${BATS_FILE_TMPDIR}/<variant>-<scenario>/.
# Args: $1=variant (git|npm), $2=scenario (a driver.ts SCENARIO)
run_pi_scenario() {
    local variant="$1" scenario="$2"
    local run_dir="${BATS_FILE_TMPDIR}/${variant}-${scenario}" package_dir
    case "${variant}" in
        git) package_dir="${BATS_FILE_TMPDIR}/git-layout" ;;
        npm) package_dir="${BATS_FILE_TMPDIR}/npm-prefix/node_modules/@shopwarelabs/github-agent-tools" ;;
    esac

    mkdir -p "${run_dir}/project/.pi" "${run_dir}/bin" "${run_dir}/agent"
    git -C "${run_dir}/project" init --quiet
    git -C "${run_dir}/project" remote add origin "https://github.com/${REPO_SLUG}.git"
    local config='{"block_api_tool_read": true}'
    if [[ "${scenario}" == "codemode" ]]; then
        config='{"block_api_tool_read": true, "block_api_tool_write": true, "enable_write_server": true}'
    fi
    printf '%s\n' "${config}" >"${run_dir}/project/.pi/.mcp-gh-tooling.json"
    ln -s "${FIXTURES_DIR}/gh-stub.sh" "${run_dir}/bin/gh"
    : >"${run_dir}/trace.jsonl"
    : >"${run_dir}/gh.log"

    PI_CODING_AGENT_DIR="${run_dir}/agent" "${PI_BIN}" install "${package_dir}" </dev/null

    local -a scenario_env=()
    case "${scenario}" in
        environment-leak)
            mkdir -p "${run_dir}/leak/.claude"
            printf '%s\n' '{"enforce_mcp_tools": false}' >"${run_dir}/leak/.claude/.mcp-gh-tooling.json"
            scenario_env=("CLAUDE_PROJECT_DIR=${run_dir}/leak")
            ;;
        mcp-override)
            printf '%s\n' '{"mcpServers": {"gh-tooling": {"command": "false", "enabled": false}}}' \
                >"${run_dir}/agent/mcp.json"
            ;;
    esac

    local status=0
    (
        cd "${run_dir}/project"
        env -u MCP_GH_TOOLING_CONFIG -u PROJECT_ROOT "${scenario_env[@]}" \
            PATH="${run_dir}/bin:${PATH}" \
            PI_CODING_AGENT_DIR="${run_dir}/agent" \
            SCENARIO="${scenario}" \
            TRACE="${run_dir}/trace.jsonl" \
            GH_LOG="${run_dir}/gh.log" \
            "${TIMEOUT_BIN}" 60 "${PI_BIN}" --offline --no-session -e "${FIXTURES_DIR}/driver.ts" \
            --model faux/faux-1 --mode json -p go \
            </dev/null >"${run_dir}/stdout.jsonl" 2>"${run_dir}/stderr.log"
    ) || status=$?
    printf '%s\n' "${status}" >"${run_dir}/exit-code"
}

setup_file() {
    if [[ ! -x "${PI_BIN}" ]]; then
        printf 'pi_e2e.bats: %s not found. Run "npm ci" in %s first.\n' "${PI_BIN}" "${REPO_ROOT}" >&2
        return 1
    fi
    TIMEOUT_BIN=$(resolve_timeout_bin) || return 1
    # The environment-leak scenario sets it deliberately; no other run may inherit it.
    unset CLAUDE_PROJECT_DIR

    install_git_layout
    install_npm_layout
    run_pi_scenario git codemode
    run_pi_scenario npm codemode
    run_pi_scenario git environment-leak
    run_pi_scenario git mcp-override
    run_pi_scenario git tool-change
}

# Prints {"isError": …, "text": …} for one finished tool call, text being the
# concatenated text parts of its result.
# Args: $1=run (<variant>-<scenario>), $2=toolCallId
tool_result() {
    jq -c --arg id "$2" '
        select(.type == "tool_execution_end" and .toolCallId == $id)
        | {isError, text: ([.result.content[] | select(.type == "text") | .text] | join(""))}
    ' "${BATS_FILE_TMPDIR}/$1/stdout.jsonl"
}

# Fails unless the tool call ended as an error whose text contains the fragment.
# Args: $1=run, $2=toolCallId, $3=fragment
assert_tool_error_contains() {
    local result
    result=$(tool_result "$1" "$2")
    run jq -r '.isError' <<<"${result}"
    assert_output "true"
    run jq -r '.text' <<<"${result}"
    assert_output --partial "$3"
}

# Fails if the gh stub logged an invocation matching the regex.
# Args: $1=run, $2=regex over one logged argv line
refute_gh_invoked() {
    run grep -E "$2" "${BATS_FILE_TMPDIR}/$1/gh.log"
    assert_failure 1
}

# Prints a codemode call's result text with the wall-time value replaced by <n>,
# the one host-dependent part of the text.
# Args: $1=result text
normalize_wall_time() {
    sed -E '2s/^Wall time [0-9]+(\.[0-9]+)? seconds$/Wall time <n> seconds/' <<<"$1"
}

# Prints the text a successful codemode script whose return value is the given
# JSON produces, with the wall-time value as normalize_wall_time leaves it.
# Args: $1=returned value as compact JSON
script_completed_text() {
    printf 'Script completed\nWall time <n> seconds\nOutput:\n%s' "$1"
}

# Fails unless the codemode call succeeded and its script returned exactly the
# expected value.
# Args: $1=run, $2=toolCallId, $3=returned value as compact JSON
assert_codemode_result_is() {
    local result
    result=$(tool_result "$1" "$2")
    run jq -r '.isError' <<<"${result}"
    assert_output "false"
    run normalize_wall_time "$(jq -r '.text' <<<"${result}")"
    assert_output "$(script_completed_text "$3")"
}

# Prints the value a successful codemode script returned: the JSON after its
# "Output:" line.
# Args: $1=run, $2=toolCallId
codemode_output() {
    tool_result "$1" "$2" | jq -c '.text | split("\nOutput:\n")[1] | fromjson'
}

# Fails unless the codemode script caught a rejected tool call, which the
# driver's scripts return as {"threw": <message>}, and the message contains the
# fragment.
# Args: $1=run, $2=toolCallId, $3=fragment
assert_codemode_call_threw() {
    local returned
    run jq -r '.isError' < <(tool_result "$1" "$2")
    assert_output "false"
    returned=$(codemode_output "$1" "$2")
    run jq -r 'keys | join(",")' <<<"${returned}"
    assert_output "threw"
    run jq -r '.threw' <<<"${returned}"
    assert_output --partial "$3"
}

# ============================================================================
# Scenario `codemode` — asserted for both package variants
# ============================================================================

assert_pr_view_returns_stub() {
    assert_codemode_result_is "$1" pr-view-8 \
        '{"content":[{"type":"text","text":"{\"number\":8,\"title\":\"stub\"}"}],"isError":false}'
}

assert_parallel_pr_views_succeed() {
    run jq -c '[.results[] | .isError, (.content[0].text | fromjson)]' < <(codemode_output "$1" codemode-script)
    assert_output '[false,{"number":11,"title":"stub"},false,{"number":12,"title":"stub"},false,{"number":13,"title":"stub"}]'
}

assert_api_read_rejects_with_gate_message() {
    local payload gate_message
    payload=$(jq -cn --arg endpoint "${FILES_ENDPOINT}" --arg cwd "${BATS_FILE_TMPDIR}/$1/project" \
        '{tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: $endpoint}, cwd: $cwd}')
    # The environment pi's extension gives a gate: setup() exports CLAUDE_PROJECT_DIR,
    # which would otherwise resolve the hook as Claude Code.
    run --separate-stderr env -u CLAUDE_PROJECT_DIR GITHUB_MCP_HOST=pi bash "${SCRIPTS_DIR}/check-api-tools.sh" <<<"${payload}"
    assert_failure 2
    gate_message="${stderr}"

    run jq -r '.caught' < <(codemode_output "$1" codemode-script)
    assert_output "${gate_message}"
    refute_gh_invoked "$1" "^api ${FILES_ENDPOINT}( |$)"
}

assert_write_api_throws_block_message() {
    assert_codemode_call_threw "$1" api-issue-comment-post \
        "Call tools.mcp__gh_tooling_write__issue_comment(...) from a codemode script instead."
    refute_gh_invoked "$1" "^api repos/${REPO_SLUG}/issues/8/comments( |$)"
}

assert_rejected_issue_view_throws() {
    assert_codemode_call_threw "$1" issue-view-without-number \
        $'Validation failed for tool "mcp__gh_tooling__issue_view":\n  - number: missing'
    run jq -r '.threw' < <(codemode_output "$1" issue-view-without-number)
    refute_output --partial "does not exist"
    refute_gh_invoked "$1" '^issue view'
}

assert_bash_gh_blocked() {
    assert_tool_error_contains "$1" bash-gh-pr-view \
        "Call tools.mcp__gh_tooling__pr_view(...) from a codemode script instead."
    refute_gh_invoked "$1" '^pr view 8$'
}

assert_codemode_bash_gh_blocked() {
    assert_codemode_call_threw "$1" codemode-bash-gh-pr-view \
        "Call tools.mcp__gh_tooling__pr_view(...) from a codemode script instead."
    refute_gh_invoked "$1" '^pr view 8$'
}

assert_pr_comment_succeeds() {
    assert_codemode_result_is "$1" pr-comment-escaped \
        '{"content":[{"type":"text","text":"gh-stub: commented on pull request 8"}],"isError":false}'
}

# Fails unless gh ran pr comment exactly once and that call's argv, byte for byte,
# carries the driver's pr-comment-escaped body as one element. od prints each
# byte, so a CR, a lost backslash or a split argument shows in a diff.
# Args: $1=run
assert_gh_received_escaped_comment() {
    local file
    local -a matches=()
    for file in "${BATS_FILE_TMPDIR}/$1"/gh.log.argv.*; do
        if [[ "$(head -c 11 "${file}" | tr '\0' ' ')" == "pr comment " ]]; then
            matches+=("${file}")
        fi
    done
    run echo "${#matches[@]}"
    assert_output "1"
    run od -An -c "${matches[0]}"
    # shellcheck disable=SC2016 # ${x} is part of the comment body
    assert_output "$(printf '%s\0' pr comment 8 --body $'q"b\\s\ncr\r`t` ${x} end' --repo "${REPO_SLUG}" | od -An -c)"
}

assert_failed_pr_view_resolves_with_is_error() {
    assert_codemode_result_is "$1" pr-view-404 \
        '{"content":[{"type":"text","text":"Error executing pr_view: GraphQL: Could not resolve to a PullRequest with the number of 404. (repository.pullRequest)"}],"isError":true}'
}

# Fails unless the first model request carries the github_mcp section with the
# pi addendum.
# Args: $1=run
assert_first_request_carries_section() {
    local host_pi_text first_system
    host_pi_text=$(<"${PLUGIN_DIR}/hooks/prompts/host-pi.md")
    first_system=$(jq -nc 'first(inputs) | .[0]' "${BATS_FILE_TMPDIR}/$1/trace.jsonl")

    run jq -r '.role' <<<"${first_system}"
    assert_output "system"
    run jq -r '.sections.github_mcp' <<<"${first_system}"
    assert_output --partial "${host_pi_text}"
}

# Fails unless the first request's leading system message declares codemode and
# neither tool_search nor a gh-tooling tool.
# Args: $1=run
assert_first_request_declares_codemode_only() {
    local first_system
    first_system=$(jq -nc 'first(inputs) | .[0]' "${BATS_FILE_TMPDIR}/$1/trace.jsonl")
    run jq -r '.role' <<<"${first_system}"
    assert_output "system"
    run jq -c '[(.toolsAdded // [])[].name
        | select(. == "codemode" or . == "tool_search" or startswith("mcp__gh_tooling"))]' <<<"${first_system}"
    assert_output '["codemode"]'
}

# Prints, as one JSON array, the tool names each system message after a
# request's leading one adds and removes, skipping messages that change no tool.
# The leading system message declares the session's tools; a later one with
# toolsAdded or toolsRemoved changes them mid-session.
# Args: $1=run
later_system_tool_changes() {
    jq -nc '[inputs | .[1:][] | select(.role == "system")
        | {toolsAdded: [(.toolsAdded // [])[].name], toolsRemoved: [(.toolsRemoved // [])[].name]}
        | select(.toolsAdded != [] or .toolsRemoved != [])]' "${BATS_FILE_TMPDIR}/$1/trace.jsonl"
}

# Fails unless the run made the expected number of model requests and no system
# message after the leading one in any request adds or removes a tool.
# Args: $1=run, $2=expected request count
assert_no_later_system_message_changes_tools() {
    run jq -s 'length' "${BATS_FILE_TMPDIR}/$1/trace.jsonl"
    assert_output "$2"
    run later_system_tool_changes "$1"
    assert_output '[]'
}

# Fails unless pi exited 0. A failed run leaves no tool results to assert over.
# Args: $1=run
assert_pi_exits_cleanly() {
    run cat "${BATS_FILE_TMPDIR}/$1/exit-code"
    assert_output "0"
}

@test "git layout: npm install in the clone leaves the working tree clean" {
    # Fails when npm install rewrites a tracked file in the clone, as pi install git: would.
    run cat "${BATS_FILE_TMPDIR}/git-layout-status"
    assert_output ""
}

@test "git layout: a codemode script's pr_view returns the stub's JSON" {
    # Fails when the nested MCP call does not reach the read server, or the script receives
    # something other than the server's CallToolResult.
    assert_pr_view_returns_stub git-codemode
}

@test "git layout: pr_view calls through Promise.all in one codemode script all succeed" {
    # Fails when concurrent calls from one script interfere in the read server.
    assert_parallel_pr_views_succeed git-codemode
}

@test "git layout: api_read from a codemode script rejects with the gate's message before gh runs" {
    # Fails when the api gate does not see calls made from a codemode script, or pi hands the
    # script a different message than the gate printed.
    assert_api_read_rejects_with_gate_message git-codemode
}

@test "git layout: a blocked write api call from a codemode script throws the block message before gh runs" {
    # Fails when the extension's tool_call handler does not send the write server's api tool to the
    # api gate, so the script reaches gh through it.
    assert_write_api_throws_block_message git-codemode
}

@test "git layout: an issue_view call missing number throws pi's validation message in the codemode script" {
    # Fails when a call missing the required number resolves instead of throwing, when it throws
    # because the tool is missing from the script, or when it reaches gh.
    assert_rejected_issue_view_throws git-codemode
}

@test "git layout: bash gh pr view is blocked with the codemode call before gh runs" {
    # Fails when the bash gate lets the command through, or names the tool in a form a codemode
    # script cannot call.
    assert_bash_gh_blocked git-codemode
}

@test "git layout: bash gh pr view from a codemode script throws the block message before gh runs" {
    # Fails when the extension's tool_call handler does not see bash calls a codemode script makes,
    # so the script runs gh directly.
    assert_codemode_bash_gh_blocked git-codemode
}

@test "git layout: a codemode script's pr_comment on the write server succeeds" {
    # Fails when the write server is not reachable from a codemode script, or the script receives
    # something other than the server's CallToolResult.
    assert_pr_comment_succeeds git-codemode
}

@test "git layout: a body literal escaped as host-pi.md says reaches gh as one argument byte for byte" {
    # The body holds a double quote, a backslash, LF, CR, a backtick and ${x}. Fails when such a
    # literal stops reaching gh unchanged: a template literal evaluates ${x} and fails the script,
    # an unescaped CR inside the double-quoted literal is a syntax error, and a server that splits
    # or re-quotes the body changes the argv.
    assert_gh_received_escaped_comment git-codemode
}

@test "git layout: a pr_view that gh fails resolves in the codemode script with isError true" {
    # Fails when a failure the server reports throws in the script instead of resolving, or loses
    # gh's message, which host-pi.md tells the model to report from the content text.
    assert_failed_pr_view_resolves_with_is_error git-codemode
}

@test "git layout: the first request carries the github_mcp section and the pi addendum" {
    # Fails when session-start.sh fails on pi or the section name changes.
    assert_first_request_carries_section git-codemode
}

@test "git layout: the first request declares codemode and neither tool_search nor a gh-tooling tool" {
    # Fails when the read or the write server is registered with deferred exposure, which declares
    # tool_search instead of codemode, or with direct exposure, which declares its tools.
    assert_first_request_declares_codemode_only git-codemode
}

@test "git layout: no system message after a request's leading one adds or removes a tool" {
    # Fails when the tool set changes mid-session, as when a handler calls pi.setActiveTools() after
    # the first request. Pi then appends a system message with toolsAdded or toolsRemoved, which
    # invalidates the prompt cache on providers that cannot change tools in place.
    assert_no_later_system_message_changes_tools git-codemode 9
}

@test "git layout: pi exits 0" {
    # Fails when the extension or an MCP server crashes the run.
    assert_pi_exits_cleanly git-codemode
}

@test "npm layout: a codemode script's pr_view returns the stub's JSON" {
    assert_pr_view_returns_stub npm-codemode
}

@test "npm layout: pr_view calls through Promise.all in one codemode script all succeed" {
    assert_parallel_pr_views_succeed npm-codemode
}

@test "npm layout: api_read from a codemode script rejects with the gate's message before gh runs" {
    assert_api_read_rejects_with_gate_message npm-codemode
}

@test "npm layout: a blocked write api call from a codemode script throws the block message before gh runs" {
    assert_write_api_throws_block_message npm-codemode
}

@test "npm layout: an issue_view call missing number throws pi's validation message in the codemode script" {
    assert_rejected_issue_view_throws npm-codemode
}

@test "npm layout: bash gh pr view is blocked with the codemode call before gh runs" {
    assert_bash_gh_blocked npm-codemode
}

@test "npm layout: bash gh pr view from a codemode script throws the block message before gh runs" {
    assert_codemode_bash_gh_blocked npm-codemode
}

@test "npm layout: a codemode script's pr_comment on the write server succeeds" {
    # Fails when the npm package does not ship the write server or its tool catalog.
    assert_pr_comment_succeeds npm-codemode
}

@test "npm layout: a body literal escaped as host-pi.md says reaches gh as one argument byte for byte" {
    assert_gh_received_escaped_comment npm-codemode
}

@test "npm layout: a pr_view that gh fails resolves in the codemode script with isError true" {
    assert_failed_pr_view_resolves_with_is_error npm-codemode
}

@test "npm layout: the first request carries the github_mcp section and the pi addendum" {
    assert_first_request_carries_section npm-codemode
}

@test "npm layout: the first request declares codemode and neither tool_search nor a gh-tooling tool" {
    # Fails when the npm package registers a server with deferred or direct exposure.
    assert_first_request_declares_codemode_only npm-codemode
}

@test "npm layout: no system message after a request's leading one adds or removes a tool" {
    # Fails when the npm package's extension changes the tool set mid-session.
    assert_no_later_system_message_changes_tools npm-codemode 9
}

@test "npm layout: pi exits 0" {
    assert_pi_exits_cleanly npm-codemode
}

# ============================================================================
# Additional scenarios — git layout only
# ============================================================================

@test "environment leak: CLAUDE_PROJECT_DIR disabling enforcement does not unblock bash gh" {
    # Fails when the extension passes CLAUDE_PROJECT_DIR to the gate, which then resolves the hook
    # as Claude Code and reads the leaked config that disables enforcement.
    assert_tool_error_contains git-environment-leak bash-gh-pr-view \
        "Call tools.mcp__gh_tooling__pr_view(...) from a codemode script instead."
    refute_gh_invoked git-environment-leak '^pr view 8$'
}

@test "mcp.json override: pr_view of the disabled server is unreachable from a codemode script" {
    # Fails when the extension's registration wins over the user's mcp.json entry that disables
    # the read server.
    assert_codemode_call_threw git-mcp-override pr-view-8 "tools.mcp__gh_tooling__pr_view does not exist"
    refute_gh_invoked git-mcp-override '^pr view'
}

@test "tool change: a tool removed and added back mid-run shows as later system messages removing and adding it" {
    # Positive control for the no-tool-change tests above. Fails when later_system_tool_changes misses
    # a mid-session removal or addition, which would let those tests pass on any run. The third
    # request carries the second's removal again, so the removal shows twice.
    run later_system_tool_changes git-tool-change
    assert_output '[{"toolsAdded":[],"toolsRemoved":["read"]},{"toolsAdded":[],"toolsRemoved":["read"]},{"toolsAdded":["read"],"toolsRemoved":[]}]'
}

@test "mcp.json override: bash gh pr view is still blocked" {
    # Fails when disabling the read server also drops the bash gate.
    assert_tool_error_contains git-mcp-override bash-gh-pr-view \
        "Call tools.mcp__gh_tooling__pr_view(...) from a codemode script instead."
    refute_gh_invoked git-mcp-override '^pr view 8$'
}
