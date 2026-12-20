#!/usr/bin/env bats
# bats file_tags=github-mcp,api-blocking,server
# The servers apply the api_read/api endpoint rules to a tools/call themselves,
# so an MCP client that runs no enforcement hook is held to them too.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    # A private copy: these tests start the servers directly, and running them
    # in place would append to the shared plugin directory's logs.
    PLUGIN_COPY="${BATS_TEST_TMPDIR}/plugin"
    cp -R "${PLUGIN_DIR}" "${PLUGIN_COPY}"
    GH_SERVER_COPY_DIR="${PLUGIN_COPY}/mcp-server-gh"
    PROJECT_DIR="${BATS_TEST_TMPDIR}/project"
    mkdir -p "${PROJECT_DIR}"

    # A gh on PATH that records every call but the escape-flag probe and
    # answers with a fixed body, so a test can tell whether the tool ran.
    GH_CALLS="${BATS_TEST_TMPDIR}/gh-calls"
    STUB_BIN="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "${STUB_BIN}"
    cat > "${STUB_BIN}/gh" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "api --help" ]] && exit 0
printf '%s\n' "$*" >> "${GH_CALLS}"
printf '%s\n' '{"stub": "answered"}'
STUB
    chmod +x "${STUB_BIN}/gh"
}

# Send one tools/call to a server, with no host hook in between, and print the
# response line.
# Args: $1=server script, $2=tool name, $3=arguments JSON
call_server_tool() {
    local params
    params=$(jq -nc --arg name "$2" --argjson args "$3" '{name: $name, arguments: $args}')
    jsonrpc_request "tools/call" 1 "${params}" \
        | env PATH="${STUB_BIN}:${PATH}" GH_CALLS="${GH_CALLS}" PROJECT_ROOT="${PROJECT_DIR}" \
            bash "${GH_SERVER_COPY_DIR}/$1" 2>/dev/null \
        | tail -1
}

write_config() {
    printf '%s\n' "$1" > "${PROJECT_DIR}/.mcp-gh-tooling.json"
}

# Assert the call ran the tool: no error, the stub's body, and the endpoint
# reached gh.
# Args: $1=response line, $2=endpoint
assert_tool_ran() {
    [[ "$(jq -r '.result.isError' <<<"$1")" == "false" ]] || fail "expected a tool result, got: $1"
    [[ "$(jq -r '.result.content[0].text' <<<"$1")" == *'"stub": "answered"'* ]] || fail "expected the stub's body, got: $1"
    grep -qF "api $2" "${GH_CALLS}" || fail "gh was not called for $2"
}

# Fails when a server stops sourcing its before-tool hook, or the hook returns 0 on a match.
@test "read server refuses a blocked api_read endpoint without running gh" {
    write_config '{"block_api_tool_read": true}'

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/pulls/123/comments"}'
    assert_success

    [[ "$(jq -r '.result.isError' <<<"${output}")" == "true" ]] || fail "expected an error result, got: ${output}"
    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Use the mcp__plugin_github-mcp_gh-tooling__pr_comments MCP tool instead."* ]] || fail "missing the block message: ${text}"
    [[ "${text}" == *"Bad command detected: api GET repos/shopware/shopware/pulls/123/comments"* ]] || fail "missing the blocked call: ${text}"
    [[ ! -e "${GH_CALLS}" ]] || fail "gh ran: $(cat "${GH_CALLS}")"
}

# Fails when the hook refuses a call that no rule matches.
@test "read server runs an api_read endpoint that has no dedicated tool" {
    write_config '{"block_api_tool_read": true}'

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/issues/123/timeline"}'
    assert_success
    assert_tool_ran "${output}" "repos/shopware/shopware/issues/123/timeline"
}

# Fails when the hook blocks on any config file without reading the tool's flag.
@test "read server runs a dedicated-tool endpoint when block_api_tool_read is false" {
    write_config '{"block_api_tool_read": false}'

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/pulls/123/comments"}'
    assert_success
    assert_tool_ran "${output}" "repos/shopware/shopware/pulls/123/comments"
}

# Fails when the hook drops the enforce_mcp_tools check the enforcement hooks honor.
@test "read server runs a dedicated-tool endpoint when enforce_mcp_tools is false" {
    write_config '{"enforce_mcp_tools": false, "block_api_tool_read": true}'

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/pulls/123/comments"}'
    assert_success
    assert_tool_ran "${output}" "repos/shopware/shopware/pulls/123/comments"
}

# Fails when the write server's api reads block_api_tool_read instead of its own flag.
@test "write server refuses a blocked api endpoint under block_api_tool_write" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    run call_server_tool server-write.sh api '{"endpoint": "repos/shopware/shopware/issues/123/comments", "method": "POST"}'
    assert_success

    [[ "$(jq -r '.result.isError' <<<"${output}")" == "true" ]] || fail "expected an error result, got: ${output}"
    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Use the mcp__plugin_github-mcp_gh-tooling-write__issue_comment MCP tool instead."* ]] || fail "missing the block message: ${text}"
    [[ ! -e "${GH_CALLS}" ]] || fail "gh ran: $(cat "${GH_CALLS}")"
}

# Fails when the hook resolves an omitted method to GET for a call that carries a body, which lets a write past the block.
@test "write server refuses an api call that posts through a body with no method" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    run call_server_tool server-write.sh api '{"endpoint": "repos/shopware/shopware/issues", "body": "{\"title\": \"Release notes\"}"}'
    assert_success

    [[ "$(jq -r '.result.isError' <<<"${output}")" == "true" ]] || fail "expected an error result, got: ${output}"
    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Use the mcp__plugin_github-mcp_gh-tooling-write__issue_create MCP tool instead."* ]] || fail "missing the block message: ${text}"
    [[ ! -e "${GH_CALLS}" ]] || fail "gh ran: $(cat "${GH_CALLS}")"
}

# Fails if a body overrides an explicit PATCH method, so the comment_edit rule is missed.
@test "write server refuses a PATCH comment edit with a body" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    run call_server_tool server-write.sh api '{"endpoint": "repos/shopware/shopware/issues/comments/123", "method": "PATCH", "body": {"body": "Updated comment"}}'
    assert_success

    [[ "$(jq -r '.result.isError' <<<"${output}")" == "true" ]] || fail "expected an error result, got: ${output}"
    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Use the mcp__plugin_github-mcp_gh-tooling-write__comment_edit MCP tool instead."* ]] || fail "missing the block message: ${text}"
    [[ ! -e "${GH_CALLS}" ]] || fail "gh ran: $(cat "${GH_CALLS}")"
}

# Fails if the server gate ignores the GraphQL query in the body.
@test "write server refuses a GraphQL closeIssue mutation without running gh" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    local query args
    query="mutation(\$id: ID!) { closeIssue(input: {issueId: \$id}) { issue { number } } }"
    args=$(jq -cn --arg query "${query}" '{endpoint: "graphql", body: {query: $query, variables: {id: "I_1"}}}')
    run call_server_tool server-write.sh api "${args}"
    assert_success

    [[ "$(jq -r '.result.isError' <<<"${output}")" == "true" ]] || fail "expected an error result, got: ${output}"
    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Use the mcp__plugin_github-mcp_gh-tooling-write__issue_close MCP tool instead."* ]] || fail "missing the block message: ${text}"
    [[ ! -e "${GH_CALLS}" ]] || fail "gh ran: $(cat "${GH_CALLS}")"
}

# Fails if the server gate blocks GraphQL mutations that have no dedicated tool.
@test "write server runs a GraphQL mutation without a dedicated tool" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    local query args
    query="mutation(\$id: ID!) { pinIssue(input: {issueId: \$id}) { issue { id } } }"
    args=$(jq -cn --arg query "${query}" '{endpoint: "graphql", body: {query: $query, variables: {id: "I_1"}}}')
    run call_server_tool server-write.sh api "${args}"
    assert_success
    assert_tool_ran "${output}" "graphql"
}

# Fails when the read server's api_read reads block_api_tool_write instead of its own flag.
@test "block_api_tool_write leaves the read server's api_read running" {
    write_config '{"enable_write_server": true, "block_api_tool_write": true}'

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/pulls/123/comments"}'
    assert_success
    assert_tool_ran "${output}" "repos/shopware/shopware/pulls/123/comments"
}

# Fails when the hook ignores GITHUB_MCP_HOST and spells pi's tools as plain MCP names.
@test "read server on pi names the dedicated tool as a codemode call" {
    write_config '{"block_api_tool_read": true}'
    export GITHUB_MCP_HOST="pi"

    run call_server_tool server-read.sh api_read '{"endpoint": "repos/shopware/shopware/pulls/123/comments"}'
    assert_success

    local text
    text=$(jq -r '.result.content[0].text' <<<"${output}")
    [[ "${text}" == *"Call tools.mcp__gh_tooling__pr_comments(...) from a codemode script instead."* ]] || fail "missing the codemode spelling: ${text}"
}

run_server() {
    local server="$1"
    jsonrpc_request "initialize" 1 \
        | env PATH="${STUB_BIN}:${PATH}" GH_CALLS="${GH_CALLS}" PROJECT_ROOT="${PROJECT_DIR}" \
            bash "${GH_SERVER_COPY_DIR}/${server}"
}

# Fails when malformed config JSON falls back to defaults at server startup.
@test "read server refuses to start with a malformed config" {
    printf '%s\n' '{not json' > "${PROJECT_DIR}/.mcp-gh-tooling.json"

    run run_server server-read.sh
    assert_failure
    refute_output --partial '"jsonrpc"'
    assert_output --partial "cannot read config"
}

@test "write server refuses to start with a malformed config" {
    printf '%s\n' '{not json' > "${PROJECT_DIR}/.mcp-gh-tooling.json"

    run run_server server-write.sh
    assert_failure
    refute_output --partial '"jsonrpc"'
    assert_output --partial "cannot read config"
}

@test "read server refuses a config that is valid JSON but not an object" {
    printf '%s\n' '[]' > "${PROJECT_DIR}/.mcp-gh-tooling.json"

    run run_server server-read.sh
    assert_failure
    refute_output --partial '"jsonrpc"'
    assert_output --partial "config must be one JSON object"
}
