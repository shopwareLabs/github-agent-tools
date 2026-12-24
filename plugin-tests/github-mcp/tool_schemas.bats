#!/usr/bin/env bats
# bats file_tags=github-mcp,tool-schemas
# The tool schemas this plugin ships, checked against the vendored SDK
# validator that enforces them at call time.
#
# The SDK owns the validator's own semantics (shopwareLabs/bash-mcp-sdk,
# tests/mcp_argument_validation.bats). What only this repository can check is
# the seam: whether tools-read.json and tools-write.json describe the calls
# clients actually make, now that a declared `type` is refused when it does
# not match.
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

setup() {
    READ_TOOLS="${GH_SERVER_DIR}/tools-read.json"
    WRITE_TOOLS="${GH_SERVER_DIR}/tools-write.json"

    MCP_LOG_FILE="${BATS_TEST_TMPDIR}/server.log"
    MCP_CONFIG_FILE="/dev/null"
    PROJECT_ROOT="${BATS_TEST_TMPDIR}"
    export MCP_LOG_FILE MCP_CONFIG_FILE PROJECT_ROOT
}

teardown() {
    unset MCP_LOG_FILE MCP_CONFIG_FILE PROJECT_ROOT MCP_TOOLS_LIST_FILE
}

# Source the vendored SDK against one tool list. Deferred to the test body so
# each test picks the read or the write registry.
load_validator_for() {
    export MCP_TOOLS_LIST_FILE="$1"
    source "${SHARED_DIR}/mcpserver_core.sh"
}

# --- schema shape ---

@test "an identifier parameter accepts the number written as a string" {
    # Clients send issue and PR numbers both ways. An identifier declared
    # "integer" alone makes the string form an isError once the validator
    # enforces type, so every numeric identifier declares the union.
    # String-only identifiers (commit_id, a SHA) are not numbers and are left
    # alone.
    run jq -r '.tools[] | .name as $tool | (.inputSchema.properties // {}) | to_entries[]
        | select(.key == "number" or (.key | endswith("_id")) or (.key | endswith("_number")))
        | select(.value.type == "integer")
        | "\($tool).\(.key) is integer-only"' "${READ_TOOLS}" "${WRITE_TOOLS}"

    assert_success
    assert_output ""
}

@test "a required parameter is declared in the tool's own properties" {
    # A name in `required` but not in `properties` makes the tool uncallable
    # under additionalProperties:false — supplying it is rejected as unknown,
    # omitting it as missing.
    run jq -r '.tools[] | .name as $tool | .inputSchema as $schema
        | ($schema.required // [])[] | . as $field
        | select((($schema.properties // {}) | has($field)) | not)
        | "\($tool) requires \($field) but declares no such property"' "${READ_TOOLS}" "${WRITE_TOOLS}"

    assert_success
    assert_output ""
}

@test "a parameter's default satisfies the constraints declared beside it" {
    # A default outside its own enum, or of the wrong type, documents a call
    # the validator refuses.
    run jq -r '.tools[] | .name as $tool | (.inputSchema.properties // {}) | to_entries[]
        | .key as $field | .value as $prop
        | select($prop.default != null)
        | select(
            ($prop.enum != null and ($prop.enum | index($prop.default)) == null)
            or ($prop.type != null and (
                (if ($prop.type | type) == "array" then $prop.type else [$prop.type] end) as $names
                | all($names[]; type == "string")
                  and (any($names[];
                        if . == "integer"
                        then ($prop.default | type) == "number"
                        else ($prop.default | type) == .
                        end) | not)))
          )
        | "\($tool).\($field) default \($prop.default | tojson) violates its own schema"' \
        "${READ_TOOLS}" "${WRITE_TOOLS}"

    assert_success
    assert_output ""
}

@test "every write tool closes its schema to unknown parameters" {
    # Without additionalProperties:false the validator has nothing to check a
    # stray key against, so a misspelled or unsupported parameter is dropped and
    # the call reports success having ignored it. A write tool added later
    # without the flag is named here.
    run jq -r '.tools[]
        | select(.inputSchema.additionalProperties != false)
        | "\(.name) does not set inputSchema.additionalProperties to false"' "${WRITE_TOOLS}"

    assert_success
    assert_output ""
}

# --- validator round-trip against the shipped registries ---

@test "a read tool accepts an issue number sent as a string" {
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "issue_view" '{"number": "339", "repo": "shopwareLabs/github-agent-tools"}'

    assert_success
    assert_output ""
}

@test "a read tool accepts a project number sent as a string" {
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "project_view" '{"number": "12", "owner": "shopwareLabs"}'

    assert_success
    assert_output ""
}

@test "a read tool accepts a project number sent as an integer" {
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "project_view" '{"number": 12, "owner": "shopwareLabs"}'

    assert_success
    assert_output ""
}

@test "a write tool accepts sub-issue numbers sent as strings" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "sub_issue_add" '{"issue_number": "339", "sub_issue_number": "340"}'

    assert_success
    assert_output ""
}

@test "a write tool accepts sub-issue numbers sent as integers" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "sub_issue_add" '{"issue_number": 339, "sub_issue_number": 340}'

    assert_success
    assert_output ""
}

@test "a write tool refuses a parameter it does not declare" {
    # body_file is a gh flag with no tool parameter behind it. Before the write
    # schemas were closed it was dropped in silence: the title landed, the body
    # did not, and the call reported success.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_edit" '{"number": 1, "title": "New title", "body_file": "/tmp/body.md"}'

    assert_failure
    assert_output --partial "Unknown parameter(s): body_file"
}

@test "comment_edit refuses fallback, which would report a failed edit as a success" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "comment_edit" '{"url": "o/r/issues/1#issuecomment-2", "body": "x", "fallback": "ok"}'

    assert_failure
    assert_output --partial "Unknown parameter(s): fallback"
}

@test "comment_edit refuses an allow_other_author that is not a boolean" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "comment_edit" '{"url": "o/r/issues/1#issuecomment-2", "body": "x", "allow_other_author": "true"}'

    assert_failure
    assert_output --partial "allow_other_author expected boolean, got string"
}

@test "a paging limit sent as a string is refused, naming the parameter" {
    # The counterpart to the identifier union: limit and max_lines are
    # integer-only on purpose, so the string form must fail rather than reach
    # gh as an unvalidated value.
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "pr_list" '{"limit": "20"}'

    assert_failure
    assert_output --partial "limit expected integer, got string"
}

@test "an inline review comment refuses a key it does not declare" {
    # The comment item is passed to the REST review body as-is; a misspelled
    # key would reach GitHub unchecked without additionalProperties:false.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_submit" '{"number": 1, "event": "comment", "comments": [{"path": "a", "line": 3, "body": "x", "sied": "LEFT"}]}'

    assert_failure
    assert_output --partial "Unknown parameter(s): comments[0].sied"
}

@test "an inline review comment refuses start_line without start_side" {
    # GitHub needs both halves of a multi-line range; a lone start_line was
    # accepted before the item schema paired them.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_submit" '{"number": 1, "event": "comment", "comments": [{"path": "a", "line": 3, "body": "x", "start_line": 2}]}'

    assert_failure
    assert_output --partial "comments[0]"
    assert_output --partial "matches no oneOf alternative"
}

@test "an inline review comment accepts a paired start_line and start_side" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_submit" '{"number": 1, "event": "comment", "comments": [{"path": "a", "line": 3, "body": "x", "start_line": 2, "start_side": "LEFT"}]}'

    assert_success
    assert_output ""
}

@test "issue_field_set refuses a boolean field value" {
    # The values object becomes issue_field_values; a boolean is not a value
    # any field type accepts, and the schema rejects it before the org lookup.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_field_set" '{"number": 1, "values": {"Points": true}}'

    assert_failure
    assert_output --partial "values.Points expected string or number or array, got boolean"
}


@test "api_read refuses a non-GET method at the schema" {
    # The tool function refuses non-GET too; the schema now says so before
    # the call reaches it.
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "api_read" '{"endpoint": "rate_limit", "method": "POST"}'

    assert_failure
    assert_output --partial 'method="POST" (allowed: GET)'
}

@test "an inline review comment accepts a single-line comment" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_submit" '{"number": 1, "event": "comment", "comments": [{"path": "a", "line": 3, "body": "x", "side": "RIGHT"}]}'

    assert_success
    assert_output ""
}

@test "an inline review comment refuses start_side without start_line" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_submit" '{"number": 1, "event": "comment", "comments": [{"path": "a", "line": 3, "body": "x", "start_side": "LEFT"}]}'

    assert_failure
    assert_output --partial "comments[0]"
    assert_output --partial "matches no oneOf alternative"
}

@test "pr_review_snapshot section enum accepts every section and refuses an unknown one" {
    # Fails when the enum loses or misspells a section, or accepts a name it does not allow.
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "pr_review_snapshot" '{"number": 42, "sections": ["pull_request", "issue_comments", "reviews", "pending_review", "threads", "commits", "files"]}'

    assert_success
    assert_output ""

    run validate_tool_arguments "pr_review_snapshot" '{"number": 42, "sections": ["diff"]}'

    assert_failure
    assert_output --partial 'sections[0]="diff"'
}

@test "review comment schemas enforce range pairing, unknown keys, and a single reply target" {
    # Fails when the read validate comment item drops range pairing or unknown-key checks, or pr_review_reply drops its oneOf.
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "pr_review_validate" '{"number": 1, "comments": [{"path": "a", "line": 3, "start_line": 2}]}'
    assert_failure
    assert_output --partial "comments[0]"
    assert_output --partial "matches no oneOf alternative"

    run validate_tool_arguments "pr_review_validate" '{"number": 1, "comments": [{"path": "a", "line": 3, "sied": "LEFT"}]}'
    assert_failure
    assert_output --partial "Unknown parameter(s): comments[0].sied"

    run validate_tool_arguments "pr_review_validate" '{"number": 1, "comments": [{"path": "a", "line": 3, "start_line": 2, "start_side": "LEFT"}]}'
    assert_success
    assert_output ""

    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_reply" '{"number": 1, "body": "x"}'
    assert_failure
    assert_output --partial "matches no oneOf alternative"

    run validate_tool_arguments "pr_review_reply" '{"number": 1, "body": "x", "comment_id": 5, "thread_id": "PRRT_1"}'
    assert_failure
    assert_output --partial "matches 2 oneOf alternatives"

    run validate_tool_arguments "pr_review_reply" '{"number": 1, "body": "x", "thread_id": "PRRT_1"}'
    assert_success
    assert_output ""
}

@test "pr_review_draft enforces range pairing and excludes update ids from new anchors" {
    # Fails when a draft comment item accepts an unpaired range or combines an update id with new anchor fields.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "pr_review_draft" '{"number": 1, "comments": [{"path": "a", "line": 3, "body": "x", "start_line": 2}]}'
    assert_failure
    assert_output --partial "comments[0]"
    assert_output --partial "matches no oneOf alternative"

    run validate_tool_arguments "pr_review_draft" '{"number": 1, "comments": [{"path": "a", "line": 3, "body": "x", "start_line": 2, "start_side": "LEFT"}]}'
    assert_success
    assert_output ""

    run validate_tool_arguments "pr_review_draft" '{"number": 1, "comments": [{"comment_id": 5, "path": "a", "line": 3, "body": "x"}]}'
    assert_failure
    assert_output --partial "comments[0]"
    assert_output --partial "matches 2 oneOf alternatives"
}

@test "issue_field_set accepts string, number, and string array values at the schema" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_field_set" '{"number": 1, "values": {"Priority": "High", "Points": 2.5, "Teams": ["core", "storefront"]}}'

    assert_success
    assert_output ""
}

@test "issue_field_set accepts an empty values object to clear every field" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_field_set" '{"number": 1, "values": {}}'

    assert_success
    assert_output ""
}

@test "issue_field_set refuses a non-string array element" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_field_set" '{"number": 1, "values": {"Teams": ["core", 3]}}'

    assert_failure
    assert_output --partial "values.Teams[1] expected string, got number"
}

@test "api accepts an object body" {
    # Fails if the body is declared as a string alone, which refuses the object form of a payload.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "api" '{"endpoint": "graphql", "method": "POST", "body": {"query": "query { viewer { login } }", "variables": {"first": 3}}}'

    assert_success
    assert_output ""
}

@test "api accepts a JSON string body" {
    # Fails if the body is declared as an object alone, which refuses a payload the client serialized.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "api" '{"endpoint": "graphql", "body": "{\"query\": \"query { viewer { login } }\"}"}'

    assert_success
    assert_output ""
}

@test "api refuses an array body" {
    # Fails if the body schema drops its type and lets an array reach gh as a payload.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "api" '{"endpoint": "graphql", "body": [1, 2]}'

    assert_failure
    assert_output --partial "body expected string or object, got array"
}

@test "api refuses a number body" {
    # Fails if the body schema drops its type and lets a number reach gh as a payload.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "api" '{"endpoint": "graphql", "body": 7}'

    assert_failure
    assert_output --partial "body expected string or object, got number"
}

@test "api_read refuses a body at the schema" {
    # Fails if body is added to the read server's api_read, which is GET-only.
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "api_read" '{"endpoint": "graphql", "body": {"query": "query { viewer { login } }"}}'

    assert_failure
    assert_output --partial "Unknown parameter(s): body"
}

@test "api_read accepts an explicit GET method" {
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "api_read" '{"endpoint": "rate_limit", "method": "GET"}'

    assert_success
    assert_output ""
}

@test "api_read accepts an omitted method" {
    load_validator_for "${READ_TOOLS}"

    run validate_tool_arguments "api_read" '{"endpoint": "rate_limit"}'

    assert_success
    assert_output ""
}

@test "issue_close accepts the not_planned reason at the schema" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_close" '{"number": 1, "reason": "not_planned"}'

    assert_success
    assert_output ""
}

@test "issue_close accepts the duplicate reason at the schema" {
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_close" '{"number": 1, "reason": "duplicate"}'

    assert_success
    assert_output ""
}

@test "issue_close refuses a reason outside the enum, naming the allowed values" {
    # tool_issue_close does not check the reason itself; this refusal is the
    # only gate before gh.
    load_validator_for "${WRITE_TOOLS}"

    run validate_tool_arguments "issue_close" '{"number": 1, "reason": "wontfix"}'

    assert_failure
    assert_output --partial 'reason="wontfix" (allowed: completed, not_planned, duplicate)'
}

# Label arrays are validated before gh runs, so each schema needs a blank-name
# refusal and a valid multi-word acceptance case.
_assert_label_name_accepted() {
    local tool="$1" args="$2"
    load_validator_for "${WRITE_TOOLS}"
    run validate_tool_arguments "${tool}" "${args}"
    assert_success
    assert_output ""
}

_assert_blank_label_refused() {
    local tool="$1" args="$2"
    load_validator_for "${WRITE_TOOLS}"
    run validate_tool_arguments "${tool}" "${args}"
    assert_failure
    assert_output --partial 'labels[0]="  " does not match pattern'
}

bats_test_function --description "pr_create accepts a label name with spaces" -- _assert_label_name_accepted "pr_create" '{"title": "t", "labels": ["good first issue"]}'
bats_test_function --description "pr_create refuses a blank label name" -- _assert_blank_label_refused "pr_create" '{"title": "t", "labels": ["  "]}'
bats_test_function --description "pr_edit accepts a label name with spaces" -- _assert_label_name_accepted "pr_edit" '{"number": 1, "labels": ["good first issue"]}'
bats_test_function --description "pr_edit refuses a blank label name" -- _assert_blank_label_refused "pr_edit" '{"number": 1, "labels": ["  "]}'
bats_test_function --description "issue_create accepts a label name with spaces" -- _assert_label_name_accepted "issue_create" '{"title": "t", "labels": ["good first issue"]}'
bats_test_function --description "issue_create refuses a blank label name" -- _assert_blank_label_refused "issue_create" '{"title": "t", "labels": ["  "]}'
bats_test_function --description "issue_edit accepts a label name with spaces" -- _assert_label_name_accepted "issue_edit" '{"number": 1, "labels": ["good first issue"]}'
bats_test_function --description "issue_edit refuses a blank label name" -- _assert_blank_label_refused "issue_edit" '{"number": 1, "labels": ["  "]}'
bats_test_function --description "label_add accepts a label name with spaces" -- _assert_label_name_accepted "label_add" '{"number": 1, "type": "pr", "labels": ["good first issue"]}'
bats_test_function --description "label_add refuses a blank label name" -- _assert_blank_label_refused "label_add" '{"number": 1, "type": "pr", "labels": ["  "]}'
bats_test_function --description "label_remove accepts a label name with spaces" -- _assert_label_name_accepted "label_remove" '{"number": 1, "type": "pr", "labels": ["good first issue"]}'
bats_test_function --description "label_remove refuses a blank label name" -- _assert_blank_label_refused "label_remove" '{"number": 1, "type": "pr", "labels": ["  "]}'
