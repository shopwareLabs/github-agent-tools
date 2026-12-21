#!/usr/bin/env bats
# bats file_tags=github-mcp,linked-worktree,entry-points
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/config_fixtures'

setup() {
    isolate_git
}

# Assert both MCP servers select the marker config with the given working
# directory and environment assignments.
# Args: $1 marker word, $2 workdir, remaining VAR=value assignments
assert_servers_select_marker() {
    local marker="$1"
    local workdir="$2"
    shift 2
    local -a env_args=()
    while (( $# )); do
        env_args+=("$1")
        shift
    done
    local params tool_count read_text

    params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build read params"
    server_exchange read tools/call "${params}" "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "read server failed for marker ${marker} (status ${status}): ${stderr}"
    [[ "$(printf '%s\n' "${output}" | jq -r '.result.isError // false' 2>/dev/null)" == "true" ]] || fail "read server did not enforce marker ${marker}: ${output}"
    read_text=$(printf '%s\n' "${output}" | jq -r '.result.content[0].text // empty' 2>/dev/null) || fail "read server response not parseable for marker ${marker}"
    [[ "${read_text}" == *pr_comments* ]] || fail "read server block message lacked pr_comments for marker ${marker}: ${read_text}"

    server_exchange write tools/list '{}' "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "write server failed for marker ${marker} (status ${status}): ${stderr}"
    tool_count=$(printf '%s\n' "${output}" | jq -r '.result.tools | length' 2>/dev/null) || fail "write server response not parseable for marker ${marker}"
    [[ "${tool_count}" -gt 0 ]] || fail "write server found no tools for marker ${marker}"
}

assert_linked_worktree_inheritance() {
    local host="$1"
    local pointer="$2"
    local repo="${FX_ROOT}/inherit-${host}-${pointer}"
    local wt="${FX_ROOT}/inherit-${host}-${pointer}-wt"
    local marker="inherit-${host}-${pointer}"

    make_repo "${repo}"
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "${marker}"
    add_linked_worktree "${repo}" "${wt}" "${pointer}"
    if [[ "${host}" == "claude" ]]; then
        assert_entry_points_select "${marker}" "${wt}" "${host}" "CLAUDE_PROJECT_DIR=${wt}"
    else
        assert_entry_points_select "${marker}" "${wt}" "${host}"
    fi
}

assert_editor_directory_agreement() {
    local host="$1"
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_marker_config "${repo}/.cursor/${FX_CONFIG_NAME}" "editor"
    if [[ "${host}" == "claude" ]]; then
        assert_entry_points_select "editor" "${wt}" "${host}" "CLAUDE_PROJECT_DIR=${wt}"
    else
        assert_entry_points_select "editor" "${wt}" "${host}"
    fi
}

make_stale_project_fixture() {
    local wt="$1"
    local stale="$2"
    local marker="$3"
    local repo="${wt}-main"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/${FX_CONFIG_NAME}" "${marker}"
    write_config "${stale}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": false}'
}

@test "linked worktree inheritance works for claude with an absolute gitdir pointer" {
    # Fails when claude or the absolute gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance claude abs
}

@test "linked worktree inheritance works for claude with a relative gitdir pointer" {
    # Fails when claude or the relative gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance claude rel
}

@test "linked worktree inheritance works for pi with an absolute gitdir pointer" {
    # Fails when pi or the absolute gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance pi abs
}

@test "linked worktree inheritance works for pi with a relative gitdir pointer" {
    # Fails when pi or the relative gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance pi rel
}

@test "linked worktree inheritance works for codex with an absolute gitdir pointer" {
    # Fails when codex or the absolute gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance codex abs
}

@test "linked worktree inheritance works for codex with a relative gitdir pointer" {
    # Fails when codex or the relative gitdir pointer misses main-checkout fallback or an entry point disagrees.
    assert_linked_worktree_inheritance codex rel
}

@test "hooks and servers agree on editor-directory configs for claude" {
    # Fails when hooks and servers disagree on selecting an editor-directory config for claude during fallback.
    assert_editor_directory_agreement claude
}

@test "hooks and servers agree on editor-directory configs for pi" {
    # Fails when hooks and servers disagree on selecting an editor-directory config for pi during fallback.
    assert_editor_directory_agreement pi
}

@test "hooks and servers agree on editor-directory configs for codex" {
    # Fails when hooks and servers disagree on selecting an editor-directory config for codex during fallback.
    assert_editor_directory_agreement codex
}

@test "pi ignores a stale CLAUDE_PROJECT_DIR in hooks and servers" {
    # Fails when pi honors an inherited CLAUDE_PROJECT_DIR instead of the worktree anchor.
    local wt="${FX_ROOT}/live-pi-wt"
    local stale="${FX_ROOT}/stale-pi"

    make_stale_project_fixture "${wt}" "${stale}" "live-pi"

    assert_entry_points_select "live-pi" "${wt}" pi "CLAUDE_PROJECT_DIR=${stale}"
}

@test "codex ignores a stale CLAUDE_PROJECT_DIR in hooks and servers" {
    # Fails when hooks require the server's GITHUB_MCP_HOST marker to ignore CLAUDE_PROJECT_DIR.
    local wt="${FX_ROOT}/live-codex-wt"
    local stale="${FX_ROOT}/stale-codex"
    local session_payload gh_payload api_payload
    local expected_block="Use the mcp__gh_tooling__pr_comments MCP tool instead."
    local -a hook_env=("PLUGIN_ROOT=${PLUGIN_DIR}" "CLAUDE_PLUGIN_ROOT=${PLUGIN_DIR}" "CLAUDE_PROJECT_DIR=${stale}")

    make_stale_project_fixture "${wt}" "${stale}" "live-codex"
    session_payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd}')
    gh_payload=$(jq -nc --arg cwd "${wt}" \
        '{cwd: $cwd, tool_input: {command: "gh api repos/owner/repo/pulls/1/comments"}}')
    api_payload=$(jq -nc --arg cwd "${wt}" \
        '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}')

    assert_servers_select_marker "live-codex" "${wt}" "GITHUB_MCP_HOST=codex" "CLAUDE_PROJECT_DIR=${stale}"

    run_script_in "${SESSION_SCRIPT}" "${FX_CWD}" "${session_payload}" "${hook_env[@]}"
    assert_success
    jq -e '.hookSpecificOutput.additionalContext | contains("- marker-live-codex: fixture marker")' <<<"${output}" >/dev/null \
        || fail "session-start did not load the payload config: ${output}"

    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${FX_CWD}" "${gh_payload}" "${hook_env[@]}"
    assert_failure 2
    assert_equal "${stderr%%$'\n'*}" "${expected_block}"

    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${FX_CWD}" "${api_payload}" "${hook_env[@]}"
    assert_failure 2
    assert_equal "${stderr%%$'\n'*}" "${expected_block}"
}

@test "a write-disabled worktree config stays selected over a main enabled config" {
    # Fails when write server or session-start falls back to a main enable_write_server config.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local payload context

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "main"
    write_config "${wt}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": true, "enable_write_server": false, "labels": {"marker-disabled": "fixture marker"}}'

    server_exchange write tools/list '{}' "${wt}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -eq 0 ]] || fail "write server failed (status ${status}): ${stderr}"
    printf '%s\n' "${output}" | jq -e '.result.tools == []' >/dev/null || fail "write server used the main enabled config: ${output}"

    payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd}') || fail "cannot build session payload"
    run_script_in "${SESSION_SCRIPT}" "${wt}" "${payload}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -eq 0 ]] || fail "session-start failed (status ${status}): ${stderr}"
    context=$(printf '%s\n' "${output}" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null) || fail "session-start output not parseable: ${output}"
    [[ "${context}" == *"Write operations are disabled"* ]] || fail "session-start did not report write disabled: ${output}"
    [[ "${context}" == *"- marker-disabled: fixture marker"* ]] || fail "session-start did not load the worktree config: ${output}"
    [[ "${context}" != *"marker-main"* ]] || fail "session-start loaded the main config instead of the worktree config"
}

@test "a malformed worktree config fails closed in every entry point instead of falling back to main" {
    # Fails when any entry point falls back to the main valid config or accepts a malformed selection.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local payload

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "main"
    write_config "${wt}/${FX_CONFIG_NAME}" '{not json'

    server_exchange read tools/list '{}' "${wt}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -ne 0 ]] || fail "read server started with a malformed config"
    [[ -z "${output}" ]] || fail "read server emitted a protocol response for a malformed config: ${output}"
    [[ "${stderr}" == *"cannot read config"* ]] || fail "read server did not report the malformed config: ${stderr}"

    server_exchange write tools/list '{}' "${wt}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -ne 0 ]] || fail "write server started with a malformed config"
    [[ -z "${output}" ]] || fail "write server emitted a protocol response for a malformed config: ${output}"
    [[ "${stderr}" == *"cannot read config"* ]] || fail "write server did not report the malformed config: ${stderr}"

    payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd}') || fail "cannot build session payload"
    run_script_in "${SESSION_SCRIPT}" "${wt}" "${payload}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -eq 1 ]] || fail "session-start did not fail on a malformed worktree config (status ${status}): ${stderr}"
    [[ "${stderr}" == *"cannot read config"* ]] || fail "session-start did not report the malformed config: ${stderr}"

    payload=$(jq -nc --arg cwd "${wt}" --arg cmd "gh pr view 1" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "cannot build check-gh payload"
    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${wt}" "${payload}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -eq 2 ]] || fail "check-gh-tools did not fail closed on a malformed worktree config (status ${status}): ${stderr}"
    [[ "${stderr}" == *"cannot read config"* ]] || fail "check-gh-tools did not report the malformed config: ${stderr}"

    payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build check-api payload"
    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${wt}" "${payload}" "CLAUDE_PROJECT_DIR=${wt}"
    [[ "${status}" -eq 2 ]] || fail "check-api-tools did not fail closed on a malformed worktree config (status ${status}): ${stderr}"
    [[ "${stderr}" == *"cannot read config"* ]] || fail "check-api-tools did not report the malformed config: ${stderr}"
}

@test "server anchor precedence prefers PROJECT_ROOT over CLAUDE_PROJECT_DIR and cwd" {
    # Fails when either server uses CLAUDE_PROJECT_DIR or cwd ahead of PROJECT_ROOT.
    local root_project="${FX_ROOT}/root-project"
    local claude_project="${FX_ROOT}/claude-project"
    local cwd_project="${FX_ROOT}/cwd-project"

    write_marker_config "${root_project}/${FX_CONFIG_NAME}" "root-anchor"
    write_config "${claude_project}/${FX_CONFIG_NAME}" '{}'
    write_config "${cwd_project}/${FX_CONFIG_NAME}" '{}'

    assert_servers_select_marker "root-anchor" "${cwd_project}" \
        "PROJECT_ROOT=${root_project}" "CLAUDE_PROJECT_DIR=${claude_project}"
}

@test "server anchor follows CLAUDE_PROJECT_DIR when PROJECT_ROOT is unset or empty" {
    # Fails when an empty PROJECT_ROOT pins an anchor or falls through to cwd instead of CLAUDE_PROJECT_DIR.
    local claude_project="${FX_ROOT}/claude-project"
    local cwd_project="${FX_ROOT}/cwd-project"

    write_marker_config "${claude_project}/${FX_CONFIG_NAME}" "claude-anchor"
    write_config "${cwd_project}/${FX_CONFIG_NAME}" '{}'

    assert_servers_select_marker "claude-anchor" "${cwd_project}" \
        "PROJECT_ROOT=" "CLAUDE_PROJECT_DIR=${claude_project}"
    assert_servers_select_marker "claude-anchor" "${cwd_project}" \
        "CLAUDE_PROJECT_DIR=${claude_project}"
}

@test "server anchor falls back to cwd when PROJECT_ROOT and CLAUDE_PROJECT_DIR are empty or unset" {
    # Fails when empty anchor variables suppress cwd resolution.
    local claude_project="${FX_ROOT}/claude-project"
    local cwd_project="${FX_ROOT}/cwd-project"

    write_marker_config "${cwd_project}/${FX_CONFIG_NAME}" "cwd-anchor"
    write_config "${claude_project}/${FX_CONFIG_NAME}" '{}'

    assert_servers_select_marker "cwd-anchor" "${cwd_project}" \
        "PROJECT_ROOT=" "CLAUDE_PROJECT_DIR="
    assert_servers_select_marker "cwd-anchor" "${cwd_project}"
}

@test "a Claude hook anchors on CLAUDE_PROJECT_DIR over the payload cwd" {
    # Fails when a Claude hook resolves against the payload cwd instead of CLAUDE_PROJECT_DIR.
    local claude_project="${FX_ROOT}/claude-hook"
    local payload_project="${FX_ROOT}/payload-hook"
    local payload

    write_marker_config "${claude_project}/${FX_CONFIG_NAME}" "claude-hook"
    write_config "${payload_project}/${FX_CONFIG_NAME}" '{}'
    payload=$(jq -nc --arg cwd "${payload_project}" --arg cmd "gh api repos/owner/repo/pulls/1/comments" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "cannot build hook payload"

    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${payload_project}" "${payload}" "CLAUDE_PROJECT_DIR=${claude_project}"
    [[ "${status}" -eq 2 ]] || fail "Claude hook did not resolve CLAUDE_PROJECT_DIR (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_comments* ]] || fail "Claude hook block message lacked pr_comments: ${stderr}"
}

@test "a hook with a payload missing cwd does not fall back to the process cwd" {
    # Fails when a missing payload cwd makes hooks discover config in the process working directory.
    local payload

    write_config "${FX_CWD}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": false}'
    payload=$(jq -nc --arg cmd "gh pr view 1" '{tool_input: {command: $cmd}}') || fail "cannot build payload without cwd"

    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${FX_CWD}" "${payload}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 2 ]] || fail "hook allowed the command after reading the process cwd config (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_view* ]] || fail "hook block message lacked pr_view: ${stderr}"
}

@test "an absolute override is selected by every entry point" {
    # Fails when an MCP_GH_TOOLING_CONFIG override is ignored by hooks or servers.
    local anchor="${FX_ROOT}/project"
    local override="${FX_ROOT}/override/${FX_CONFIG_NAME}"

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    write_config "${anchor}/.claude/${FX_CONFIG_NAME}" '{}'
    write_marker_config "${override}" "override-abs"

    assert_entry_points_select "override-abs" "${FX_CWD}" "claude" \
        "CLAUDE_PROJECT_DIR=${anchor}" "MCP_GH_TOOLING_CONFIG=${override}"
}

@test "a relative override resolves against the project anchor in every entry point" {
    # Fails when a relative override resolves against the process cwd or local discovery runs instead.
    local anchor="${FX_ROOT}/project"
    local override="${anchor}/configs/override.json"

    write_config "${anchor}/.claude/${FX_CONFIG_NAME}" '{}'
    write_marker_config "${override}" "override-rel"
    write_config "${FX_CWD}/configs/override.json" '{}'

    assert_entry_points_select "override-rel" "${FX_CWD}" "claude" \
        "CLAUDE_PROJECT_DIR=${anchor}" "MCP_GH_TOOLING_CONFIG=configs/override.json"
}

@test "an empty override is treated as unset in every entry point" {
    # Fails when an explicitly empty MCP_GH_TOOLING_CONFIG blocks normal discovery.
    local anchor="${FX_ROOT}/project"

    write_marker_config "${anchor}/.claude/${FX_CONFIG_NAME}" "override-empty"
    write_config "${FX_CWD}/${FX_CONFIG_NAME}" '{}'

    assert_entry_points_select "override-empty" "${FX_CWD}" "claude" \
        "CLAUDE_PROJECT_DIR=${anchor}" "MCP_GH_TOOLING_CONFIG="
}

@test "a missing override does not fall back to discovery in the read server" {
    # Fails when a missing override makes the read server discover a present decoy config.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local params

    write_config "${anchor}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": true, "block_api_tool_read": true}'
    params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build read params"

    server_exchange read tools/call "${params}" "${anchor}" \
        "GITHUB_MCP_HOST=pi" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 0 ]] || fail "read server failed on a missing override (status ${status}): ${stderr}"
    [[ "$(printf '%s\n' "${output}" | jq -r '.result.isError // false' 2>/dev/null)" == "false" ]] || fail "read server loaded the decoy config: ${output}"
    grep -qF "repos/owner/repo/pulls/1/comments" "${FX_GH_LOG}" || fail "read server did not run api_read"
}

@test "a missing override does not fall back to discovery in the write server" {
    # Fails when a missing override makes the write server discover a present write-enabled decoy.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local tool_count

    write_config "${anchor}/${FX_CONFIG_NAME}" '{"enable_write_server": true}'

    server_exchange write tools/list '{}' "${anchor}" \
        "GITHUB_MCP_HOST=pi" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 0 ]] || fail "write server failed on a missing override (status ${status}): ${stderr}"
    tool_count=$(printf '%s\n' "${output}" | jq -r '.result.tools | length' 2>/dev/null) || fail "write server response not parseable"
    [[ "${tool_count}" -eq 0 ]] || fail "write server loaded the decoy config: ${output}"
}

@test "a missing override does not fall back to discovery in session-start" {
    # Fails when a missing override makes session-start discover a decoy that silences the directive.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local payload

    write_config "${anchor}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": false}'
    payload=$(jq -nc --arg cwd "${anchor}" '{cwd: $cwd}') || fail "cannot build session payload"

    run_script_in "${SESSION_SCRIPT}" "${anchor}" "${payload}" \
        "GITHUB_MCP_HOST=pi" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 0 ]] || fail "session-start failed on a missing override (status ${status}): ${stderr}"
    printf '%s' "${output}" | jq -e '.hookSpecificOutput.additionalContext | length > 0' >/dev/null || fail "session-start loaded the decoy config or emitted no directive"
}

@test "a missing override does not fall back to discovery in check-gh-tools" {
    # Fails when a missing override makes check-gh-tools load a decoy that disables enforcement.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local payload

    write_config "${anchor}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": false}'
    payload=$(jq -nc --arg cwd "${anchor}" --arg cmd "gh pr view 1" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "cannot build hook payload"

    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${anchor}" "${payload}" \
        "GITHUB_MCP_HOST=pi" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 2 ]] || fail "check-gh-tools allowed the command after loading the decoy (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_view* ]] || fail "check-gh-tools block message lacked pr_view: ${stderr}"
}

@test "a missing override does not fall back to discovery in check-api-tools" {
    # Fails when a missing override makes check-api-tools load a decoy that enables API blocking.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local payload

    write_config "${anchor}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": true, "block_api_tool_read": true}'
    payload=$(jq -nc --arg cwd "${anchor}" '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build hook payload"

    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${anchor}" "${payload}" \
        "GITHUB_MCP_HOST=pi" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 0 ]] || fail "check-api-tools blocked after loading the decoy (status ${status}): ${stderr}"
}

@test "a worktree subdirectory anchor loads the main config in every entry point" {
    # Fails when hooks or servers fail to normalize a worktree subdirectory anchor for fallback.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "subdir"

    assert_entry_points_select "subdir" "${wt}/sub/dir" "pi"
}

@test "a server started in a worktree subdirectory resolves relative log_file against PROJECT_ROOT" {
    # Fails when config search changes PROJECT_ROOT or resolves log_file against the worktree root.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local subdir="${wt}/sub/dir"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local tool_count

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{"enforce_mcp_tools": true, "block_api_tool_read": true, "enable_write_server": true, "log_file": "extra.log"}'

    server_exchange read tools/list '{}' "${subdir}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 0 ]] || fail "read server failed in subdirectory (status ${status}): ${stderr}"
    [[ -f "${subdir}/extra.log" ]] || fail "read server did not resolve relative log_file against PROJECT_ROOT"
    [[ ! -e "${wt}/extra.log" ]] || fail "read server resolved relative log_file against the worktree root"
    [[ ! -e "${repo}/extra.log" ]] || fail "read server resolved relative log_file against the main checkout root"

    rm -f "${subdir}/extra.log" || fail "cannot remove extra log"
    server_exchange write tools/list '{}' "${subdir}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 0 ]] || fail "write server failed in subdirectory (status ${status}): ${stderr}"
    tool_count=$(printf '%s\n' "${output}" | jq -r '.result.tools | length' 2>/dev/null) || fail "write server response not parseable"
    [[ "${tool_count}" -gt 0 ]] || fail "write server did not find the main config from the subdirectory"
    [[ -f "${subdir}/extra.log" ]] || fail "write server did not resolve relative log_file against PROJECT_ROOT"
}

@test "a server resolves relative log_file against the startup cwd while loading config from CLAUDE_PROJECT_DIR" {
    # Fails when a server resolves relative log_file against CLAUDE_PROJECT_DIR instead of its startup cwd.
    local claude_project="${FX_ROOT}/claude-project"
    local startup_cwd="${FX_ROOT}/startup-cwd"
    local config_path="${claude_project}/.claude/${FX_CONFIG_NAME}"

    mkdir -p "${startup_cwd}" || fail "cannot create ${startup_cwd}"
    write_config "${config_path}" '{"enforce_mcp_tools": true, "block_api_tool_read": true, "enable_write_server": true, "log_file": "extra.log"}'

    server_exchange read tools/list '{}' "${startup_cwd}" "CLAUDE_PROJECT_DIR=${claude_project}"
    [[ "${status}" -eq 0 ]] || fail "read server failed (status ${status}): ${stderr}"
    [[ -f "${startup_cwd}/extra.log" ]] || fail "read server did not resolve relative log_file against the startup cwd"
    [[ ! -e "${claude_project}/extra.log" ]] || fail "read server resolved relative log_file against CLAUDE_PROJECT_DIR"
}

@test "each entry point performs no worktree registry lookup for a worktree fallback" {
    # Fails when an entry point resolves configuration more than once or reintroduces a git worktree list call on fallback.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local params payload tool_count read_text

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "one-lookup"
    install_git_logger

    reset_git_log
    params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build read params"
    server_exchange read tools/call "${params}" "${wt}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 0 ]] || fail "read server failed (status ${status}): ${stderr}"
    read_text=$(printf '%s\n' "${output}" | jq -r '.result.content[0].text // empty' 2>/dev/null) || fail "read server response not parseable"
    [[ "${read_text}" == *pr_comments* ]] || fail "read server did not load marker config"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "read server performed $(registry_lookups) registry lookups"

    reset_git_log
    server_exchange write tools/list '{}' "${wt}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 0 ]] || fail "write server failed (status ${status}): ${stderr}"
    tool_count=$(printf '%s\n' "${output}" | jq -r '.result.tools | length' 2>/dev/null) || fail "write server response not parseable"
    [[ "${tool_count}" -gt 0 ]] || fail "write server did not load marker config"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "write server performed $(registry_lookups) registry lookups"

    reset_git_log
    payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd}') || fail "cannot build session payload"
    run_script_in "${SESSION_SCRIPT}" "${wt}" "${payload}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 0 ]] || fail "session-start failed (status ${status}): ${stderr}"
    [[ "${output}" == *"marker-one-lookup"* ]] || fail "session-start did not load marker config"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "session-start performed $(registry_lookups) registry lookups"

    reset_git_log
    payload=$(jq -nc --arg cwd "${wt}" --arg cmd "gh api repos/owner/repo/pulls/1/comments" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "cannot build check-gh payload"
    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${wt}" "${payload}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 2 ]] || fail "check-gh-tools failed (status ${status}): ${stderr}"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "check-gh-tools performed $(registry_lookups) registry lookups"

    reset_git_log
    payload=$(jq -nc --arg cwd "${wt}" '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build check-api payload"
    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${wt}" "${payload}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 2 ]] || fail "check-api-tools failed (status ${status}): ${stderr}"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "check-api-tools performed $(registry_lookups) registry lookups"
}

@test "resolution leaves worktree metadata untouched through every entry point" {
    # Fails when an entry point rewrites a worktree gitdir pointer or repository git config.
    local repo="${FX_ROOT}/repo"
    local wt_abs="${FX_ROOT}/wt-abs"
    local wt_rel="${FX_ROOT}/wt-rel"
    local before after

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt_abs}" abs
    add_linked_worktree "${repo}" "${wt_rel}" rel
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "metadata"

    before=$(metadata_digest "${repo}" "${wt_abs}" "${wt_rel}") || fail "cannot digest metadata before entry points"
    assert_entry_points_select "metadata" "${wt_abs}" "claude" "CLAUDE_PROJECT_DIR=${wt_abs}"
    after=$(metadata_digest "${repo}" "${wt_abs}" "${wt_rel}") || fail "cannot digest metadata after entry points"
    [[ "${before}" == "${after}" ]] || fail "worktree metadata changed through the entry points"
}

@test "non-linked-worktree shapes do not inherit a decoy config in any entry point" {
    # Fails when an entry point applies main-checkout fallback to a shape that is not a linked worktree.
    local marker="decoy"
    local super_dir="${FX_ROOT}/super"
    local bare="${FX_ROOT}/bare"
    local bare_wt="${FX_ROOT}/bare-wt"
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local forged="${FX_ROOT}/forged"
    local custom="${FX_ROOT}/custom-wt"
    local dangling="${FX_ROOT}/dangling"

    write_marker_config "${FX_ROOT}/${FX_CONFIG_NAME}" "${marker}"

    make_submodule "${super_dir}" "submod"
    write_marker_config "${super_dir}/${FX_CONFIG_NAME}" "${marker}"
    assert_entry_points_no_config "${marker}" "${super_dir}/submod" "pi"

    make_bare_with_worktree "${bare}" "${bare_wt}" abs
    write_marker_config "${bare}/${FX_CONFIG_NAME}" "${marker}"
    assert_entry_points_no_config "${marker}" "${bare_wt}" "pi"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/${FX_CONFIG_NAME}" "${marker}"
    forge_worktree "${forged}" "${wt}"
    assert_entry_points_no_config "${marker}" "${forged}" "pi"

    mkdir -p "${custom}/sub/dir" || fail "cannot create ${custom}/sub/dir"
    assert_entry_points_no_config "${marker}" "${custom}" "pi"

    mkdir -p "${dangling}/sub/dir" || fail "cannot create ${dangling}/sub/dir"
    printf 'gitdir: %s\n' "${FX_ROOT}/missing-gitdir" > "${dangling}/.git" || fail "cannot write dangling .git"
    assert_entry_points_no_config "${marker}" "${dangling}" "pi"
}

@test "a symlinked worktree anchor with a trailing slash inherits the main config in every entry point" {
    # Fails when entry points compare worktree path spellings instead of physical paths.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local link="${FX_ROOT}/wt-link"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "symlink"
    link_path "${wt}" "${link}"

    assert_entry_points_select "symlink" "${link}/" "pi"
}
