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
    local params read_text

    params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "cannot build read params"
    server_exchange read tools/call "${params}" "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "read server failed for marker ${marker} (status ${status}): ${stderr}"
    [[ "$(printf '%s\n' "${output}" | jq -r '.result.isError // false' 2>/dev/null)" == "true" ]] || fail "read server did not enforce marker ${marker}: ${output}"
    read_text=$(printf '%s\n' "${output}" | jq -r '.result.content[0].text // empty' 2>/dev/null) || fail "read server response not parseable for marker ${marker}"
    [[ "${read_text}" == *pr_comments* ]] || fail "read server block message lacked pr_comments for marker ${marker}: ${read_text}"

    server_exchange write tools/list '{}' "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "write server failed for marker ${marker} (status ${status}): ${stderr}"
    printf '%s\n' "${output}" | jq -e '.result.tools | map(.name) | index("pr_create") != null' >/dev/null \
        || fail "write server did not expose write tools for marker ${marker}: ${output}"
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

@test "linked worktree inheritance reaches both servers and all hooks" {
    # Fails when a server or hook skips main-checkout fallback, exposes no write tools, or reports write operations disabled.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_marker_config "${repo}/.claude/${FX_CONFIG_NAME}" "inherit"

    assert_entry_points_select "inherit" "${wt}" pi
}

@test "a write-disabled worktree config stays selected over a main enabled config" {
    # Fails when the write server or session-start falls back to a main enable_write_server config.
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

@test "a missing override yields no config and no discovery fallback in every entry point" {
    # Fails when a missing MCP_GH_TOOLING_CONFIG falls back to discovery in any server or hook.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    write_marker_config "${anchor}/.claude/${FX_CONFIG_NAME}" "decoy"

    assert_entry_points_no_config "decoy" "${anchor}" "MCP_GH_TOOLING_CONFIG=${missing}"
}

@test "a missing override warns on stderr in a hook and falls back to defaults" {
    # Fails when a missing MCP_GH_TOOLING_CONFIG is silent on stderr or fails the hook instead of using defaults.
    local anchor="${FX_ROOT}/project"
    local missing="${FX_ROOT}/missing-override.json"
    local payload context

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    payload=$(jq -nc --arg cwd "${anchor}" '{cwd: $cwd}') || fail "cannot build session payload"

    run_script_in "${SESSION_SCRIPT}" "${anchor}" "${payload}" "MCP_GH_TOOLING_CONFIG=${missing}"
    [[ "${status}" -eq 0 ]] || fail "session-start failed for a missing override (status ${status}): ${stderr}"
    [[ "${stderr}" == *"MCP_GH_TOOLING_CONFIG set but file not found: ${missing}"* ]] \
        || fail "session-start did not warn on stderr for a missing override: ${stderr}"
    context=$(printf '%s\n' "${output}" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null) || fail "session-start output not parseable for a missing override: ${output}"
    [[ -n "${context}" ]] || fail "session-start did not fall back to defaults for a missing override: ${output}"
}

@test "an absolute override is selected by servers and hooks" {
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

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    write_config "${anchor}/.claude/${FX_CONFIG_NAME}" '{}'
    write_marker_config "${override}" "override-rel"
    write_config "${FX_CWD}/configs/override.json" '{}'

    assert_entry_points_select "override-rel" "${FX_CWD}" "claude" \
        "CLAUDE_PROJECT_DIR=${anchor}" "MCP_GH_TOOLING_CONFIG=configs/override.json"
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

@test "pi ignores a stale CLAUDE_PROJECT_DIR in hooks and servers" {
    # Fails when pi honors an inherited CLAUDE_PROJECT_DIR instead of the worktree anchor.
    local wt="${FX_ROOT}/live-pi-wt"
    local stale="${FX_ROOT}/stale-pi"

    make_stale_project_fixture "${wt}" "${stale}" "live-pi"

    assert_entry_points_select "live-pi" "${wt}" pi "CLAUDE_PROJECT_DIR=${stale}"
}

@test "the real Codex hook environment ignores a stale CLAUDE_PROJECT_DIR" {
    # Fails when Codex requires GITHUB_MCP_HOST=codex to ignore CLAUDE_PROJECT_DIR, or its servers honor CLAUDE_PROJECT_DIR.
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

@test "a hook with a payload missing cwd does not fall back to the process cwd" {
    # Fails when a missing payload cwd makes hooks discover config in the process working directory.
    local payload

    write_config "${FX_CWD}/${FX_CONFIG_NAME}" '{"enforce_mcp_tools": false}'
    payload=$(jq -nc --arg cmd "gh pr view 1" '{tool_input: {command: $cmd}}') || fail "cannot build payload without cwd"

    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${FX_CWD}" "${payload}" "GITHUB_MCP_HOST=pi"
    [[ "${status}" -eq 2 ]] || fail "hook allowed the command after reading the process cwd config (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_view* ]] || fail "hook block message lacked pr_view: ${stderr}"
}

@test "a server started in a worktree subdirectory resolves relative log_file against PROJECT_ROOT" {
    # Fails when config search changes PROJECT_ROOT or resolves log_file against the worktree root.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local subdir="${wt}/sub/dir"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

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
    printf '%s\n' "${output}" | jq -e '.result.tools | map(.name) | index("pr_create") != null' >/dev/null \
        || fail "write server did not find the main config from the subdirectory: ${output}"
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
