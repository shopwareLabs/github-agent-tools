#!/usr/bin/env bats
# bats file_tags=github-mcp
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'

CONFIG_PREFIX="gh-tooling"

gh_hook_blocks() { assert_hook_blocks "check-gh-tools.sh" "$1" "$2"; }

# gh_api_hook_blocks: sets block_api_commands: true before asserting.
# setup() already runs with the default config; this overwrites it.
gh_api_hook_blocks() {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    assert_hook_blocks "check-gh-tools.sh" "$1" "$2"
}

# gh_api_hook_allows: sets block_api_commands: true before asserting a pass.
gh_api_hook_allows() {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "$1"
    assert_success
}

# ============================================================================
# PR subcommand blocking (enforce_mcp_tools: true, default)
# ============================================================================

# bats test_tags=blocking,pr
bats_test_function --description "blocks gh pr view → suggests pr_view" \
    -- gh_hook_blocks "gh pr view 14642" "pr_view"
bats_test_function --description "blocks gh pr view with flags → suggests pr_view" \
    -- gh_hook_blocks "gh pr view 14642 --json title,body,state" "pr_view"
bats_test_function --description "blocks gh pr diff → suggests pr_diff" \
    -- gh_hook_blocks "gh pr diff 14642" "pr_diff"
bats_test_function --description "blocks gh pr diff with file filter → suggests pr_diff" \
    -- gh_hook_blocks "gh pr diff 14642 -- src/Core/Migration.php" "pr_diff"
bats_test_function --description "blocks gh pr list → suggests pr_list" \
    -- gh_hook_blocks "gh pr list --author mitelg --state merged" "pr_list"
bats_test_function --description "blocks gh pr checks → suggests pr_checks" \
    -- gh_hook_blocks "gh pr checks 14642" "pr_checks"

# ============================================================================
# Issue subcommand blocking
# ============================================================================

# bats test_tags=blocking,issue
bats_test_function --description "blocks gh issue view → suggests issue_view" \
    -- gh_hook_blocks "gh issue view 8498 --repo shopware/shopware" "issue_view"
bats_test_function --description "blocks gh issue list → suggests issue_list" \
    -- gh_hook_blocks "gh issue list --search 'label:component/core'" "issue_list"

# ============================================================================
# Run/CI subcommand blocking
# ============================================================================

# bats test_tags=blocking,run
bats_test_function --description "blocks gh run view → suggests run_view or run_logs" \
    -- gh_hook_blocks "gh run view 21534190745" "mcp__plugin_github-mcp_gh-tooling__run_view or mcp__plugin_github-mcp_gh-tooling__run_logs"
bats_test_function --description "blocks gh run view --log-failed → suggests run_view or run_logs" \
    -- gh_hook_blocks "gh run view 22245862281 --log-failed" "mcp__plugin_github-mcp_gh-tooling__run_view or mcp__plugin_github-mcp_gh-tooling__run_logs"
bats_test_function --description "blocks gh run list → suggests run_list" \
    -- gh_hook_blocks "gh run list --branch tests/content-system-unit-tests --limit 5" "run_list"

# ============================================================================
# Search subcommand blocking
# ============================================================================

# bats test_tags=blocking,search
bats_test_function --description "blocks gh search code → suggests search_code" \
    -- gh_hook_blocks "gh search code 'addClass' --repo shopware/shopware" "search_code"
bats_test_function --description "blocks gh search repos → suggests search_repos" \
    -- gh_hook_blocks "gh search repos 'ecommerce' --owner shopware" "search_repos"
bats_test_function --description "blocks gh search commits → suggests search_commits" \
    -- gh_hook_blocks "gh search commits 'NEXT-1234' --repo shopware/shopware" "search_commits"
bats_test_function --description "blocks gh search prs → suggests search" \
    -- gh_hook_blocks "gh search prs 'NEXT-3412' --repo shopware/shopware" "search"
bats_test_function --description "blocks gh search issues → suggests search" \
    -- gh_hook_blocks "gh search issues 'attribute entity' --repo shopware/shopware" "search"

# ============================================================================
# Release subcommand blocking
# ============================================================================

# bats test_tags=blocking,release
bats_test_function --description "blocks gh release list → suggests release_list" \
    -- gh_hook_blocks "gh release list --repo actions/checkout" "release_list"
bats_test_function --description "blocks gh release view → suggests release_list" \
    -- gh_hook_blocks "gh release view v4.2.0 --repo actions/checkout" "release_list"

# ============================================================================
# Compound command blocking
# ============================================================================

# bats test_tags=blocking,compound
bats_test_function --description "blocks gh pr view in && chain → suggests pr_view" \
    -- gh_hook_blocks "git fetch && gh pr view 14642" "pr_view"
bats_test_function --description "blocks gh run view in ; chain → suggests run_view or run_logs" \
    -- gh_hook_blocks "echo 'checking CI'; gh run view 21534190745" "mcp__plugin_github-mcp_gh-tooling__run_view or mcp__plugin_github-mcp_gh-tooling__run_logs"

# ============================================================================
# Shell syntax: gh commands wherever bash runs them, never in quoted text
# ============================================================================

# Assert gh pr view inside a shell construct is blocked.
gh_nested_blocks() {
    # Fails when the parser loses the command behind the construct's keyword,
    # separator, parenthesis or brace.
    gh_hook_blocks "$1" "pr_view"
}

# bats test_tags=blocking,shell
bats_test_function --description "blocks gh pr view in a then branch" \
    -- gh_nested_blocks 'if true; then gh pr view 1; fi'
bats_test_function --description "blocks gh pr view in a while loop body" \
    -- gh_nested_blocks 'while true; do gh pr view 1; done'
bats_test_function --description "blocks gh pr view in a case arm" \
    -- gh_nested_blocks 'case x in x) gh pr view 1 ;; esac'
bats_test_function --description "blocks gh pr view in a subshell" \
    -- gh_nested_blocks '(gh pr view 1)'
bats_test_function --description "blocks gh pr view in a brace group" \
    -- gh_nested_blocks '{ gh pr view 1; }'
bats_test_function --description "blocks gh pr view in a function body" \
    -- gh_nested_blocks 'f() { gh pr view 1; }; f'
bats_test_function --description "blocks gh pr view in a process substitution" \
    -- gh_nested_blocks 'diff <(gh pr view 1) <(gh pr view 2)'
bats_test_function --description "blocks gh pr view after a newline" \
    -- gh_nested_blocks $'echo start\ngh pr view 1'
bats_test_function --description "blocks gh pr view after a pipe" \
    -- gh_nested_blocks 'true | gh pr view 1'
bats_test_function --description "blocks gh pr view after ||" \
    -- gh_nested_blocks 'false || gh pr view 1'
bats_test_function --description "blocks gh pr view after a background job" \
    -- gh_nested_blocks 'sleep 1 & gh pr view 1'
bats_test_function --description "blocks gh pr view after a [[ ]] test" \
    -- gh_nested_blocks '[[ -n x ]]&&gh pr view 1'

# bats test_tags=blocking,shell
@test "blocks gh project field-list in a command substitution assigned to a variable" {
    # Fails when commands inside $( ) are not parsed: the separator-anchored regex missed this.
    # shellcheck disable=SC2016
    gh_hook_blocks 'fields=$(gh project field-list 5 --owner sample --format json)' "project_view"
}

@test "blocks gh project field-list in a for loop body" {
    # Fails when the command after do is not read as a command.
    gh_hook_blocks 'for i in 1; do gh project field-list 1; done' "project_view"
}

@test "blocks gh pr view in a command substitution inside double quotes" {
    # Fails when double-quoted text is skipped whole instead of parsing the $( ) in it.
    # shellcheck disable=SC2016
    gh_hook_blocks 'echo "$(gh pr view 1)"' "pr_view"
}

@test "blocks gh pr view in a backtick substitution" {
    # Fails when backtick substitutions are not parsed.
    # shellcheck disable=SC2016
    gh_hook_blocks 'echo `gh pr view 1`' "pr_view"
}

@test "blocks gh pr view in a command substitution in an unquoted heredoc body" {
    # Fails when an unquoted heredoc body is skipped without parsing the $( ) bash runs in it.
    gh_hook_blocks "cat <<EOF
\$(gh pr view 1)
EOF" "pr_view"
}

@test "blocks gh pr view after redirections that precede it" {
    # Fails when a redirection or its target is taken as the command word.
    gh_hook_blocks "2>/dev/null >out.txt gh pr view 1" "pr_view"
}

@test "blocks gh pr view in a command substitution in a redirection target" {
    # Fails when a redirection target is dropped before the $( ) in it is parsed.
    # shellcheck disable=SC2016
    gh_hook_blocks 'echo x > "$(gh pr view 1 --json url -q .url)"' "pr_view"
}

@test "blocks gh pr view written with quoted command words" {
    # Fails when words are compared before their quotes are removed.
    gh_hook_blocks "\"gh\" 'pr' view 1" "pr_view"
}

@test "blocks gh pr view after a leading variable assignment" {
    # Fails when a NAME=value prefix is taken as the command word.
    gh_hook_blocks "GH_REPO=shopware/shopware gh pr view 1" "pr_view"
}

@test "blocks gh pr view inside a subshell that is never closed" {
    # Fails when an unclosed construct drops the commands read before the end of the text.
    gh_hook_blocks "(gh pr view 1" "pr_view"
}

@test "blocks gh pr view in a for loop without an in list" {
    # Fails when the do after "for NAME" is not read as a keyword.
    # shellcheck disable=SC2016
    gh_hook_blocks 'for n do gh pr view "$n"; done' "pr_view"
}

@test "blocks gh pr view on the line after a here-string" {
    # Fails when <<< is read as a heredoc, whose body would swallow the next line.
    gh_hook_blocks "cat <<< 'text'
gh pr view 1" "pr_view"
}

@test "blocks gh pr view in a 256-byte command line that ends with &" {
    # Fails when reading one character past the end trips set -u: the hook would exit 1,
    # and pi lets a call through on any exit other than 2.
    local command
    printf -v command '%-255s&' "gh pr view 1"
    gh_hook_blocks "$command" "pr_view"
}

@test "blocks gh pr view after a parameter default that contains an opening brace" {
    # Fails when a { inside ${ } is counted as nesting: bash closes it at the first }.
    # shellcheck disable=SC2016
    gh_hook_blocks 'printf "%s\n" "${body:-{}"; gh pr view 1' "pr_view"
}

# bats test_tags=allow,shell
@test "allows gh text inside single quotes" {
    # Fails when quoted text is split at its ; and matched as a command, as the raw-text regex did.
    run_hook "check-gh-tools.sh" "printf 'example; gh project field-list 1'"
    assert_success
}

@test "allows gh text single-quoted inside a command substitution" {
    # Fails when the quotes inside $( ) stop counting as quotes.
    # shellcheck disable=SC2016
    run_hook "check-gh-tools.sh" 'echo "$(echo '"'gh pr view 1'"')"'
    assert_success
}

@test "allows gh as an argument of another command" {
    # Fails when gh is matched at any word of a command instead of the command word.
    run_hook "check-gh-tools.sh" "echo gh pr view 1"
    assert_success
}


@test "allows an escaped semicolon before gh text" {
    # Fails when an escaped ; separates commands.
    run_hook "check-gh-tools.sh" 'echo a\; gh pr view 1'
    assert_success
}

@test "allows text that ends inside a quote or substitution" {
    # Fails when the parser reads past the end of the text or exits non-zero under set -u.
    # shellcheck disable=SC2016
    run_hook "check-gh-tools.sh" 'echo "unclosed $(echo '"'x \${y"
    assert_success
}

@test "a comment hides gh text, and the next line still runs" {
    # Fails when a comment is parsed as commands (pr_view, checked first, would be named)
    # or when the newline that ends it no longer separates commands.
    run_hook "check-gh-tools.sh" "echo hi # later; gh pr view 1
gh issue list"
    assert_failure 2
    assert_output --partial "issue_list"
    refute_output --partial "pr_view"
}

@test "a quoted heredoc body hides gh text, and the command after its delimiter still runs" {
    # Fails when the body is parsed as commands (pr_view, checked first, would be named) or
    # when parsing does not resume after the delimiter line.
    run_hook "check-gh-tools.sh" "cat <<'EOF'
gh pr view 1
EOF
gh issue list"
    assert_failure 2
    assert_output --partial "issue_list"
    refute_output --partial "pr_view"
}

# ============================================================================
# Allowed gh subcommands (no dedicated MCP tool → not blocked)
# ============================================================================

# bats test_tags=allow
@test "allows gh api (not blocked by enforce_mcp_tools)" {
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/pulls/14642/comments"
    assert_success
}

@test "allows gh auth login" {
    run_hook "check-gh-tools.sh" "gh auth login"
    assert_success
}

@test "allows gh run download" {
    run_hook "check-gh-tools.sh" "gh run download 21652562196 --repo shopware/shopware --name bc-check-output"
    assert_success
}

@test "allows unrelated commands" {
    run_hook "check-gh-tools.sh" "git status"
    assert_success
}

# ============================================================================
# enforce_mcp_tools: false — disables all blocking
# ============================================================================

# bats test_tags=config
@test "allows gh pr view when enforce_mcp_tools is false" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": false}'
    run_hook "check-gh-tools.sh" "gh pr view 14642"
    assert_success
}

@test "allows gh run view when enforce_mcp_tools is false" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": false}'
    run_hook "check-gh-tools.sh" "gh run view 21534190745 --log-failed"
    assert_success
}

@test "allows gh api with block_api_commands when enforce_mcp_tools is false" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": false, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/pulls/14642/comments"
    assert_success
}

@test "Claude hook suggestions use the plugin-qualified tool namespace" {
    # Fails when the tool keeps its server-ID form, which Claude Code does not expose, or when the
    # message loses the command or the description.
    run_hook "check-gh-tools.sh" "gh pr view 14642"
    assert_failure 2
    assert_output "Use the mcp__plugin_github-mcp_gh-tooling__pr_view MCP tool instead.

Bad command detected: gh pr view 14642

Use pr_view with number, repo (or repository/owner+repo), and optional fields or comments parameters."
}

@test "Codex cwd loads .codex enforcement config and uses sanitized tool name" {
    # Fails when the Codex message keeps the server-ID or plugin-qualified form, takes the pi
    # codemode call form, or loses the command or the description.
    setup_codex_config "gh-tooling" '{"enforce_mcp_tools": true}'
    run_hook "check-gh-tools.sh" "gh pr view 14642"
    assert_failure 2
    assert_output "Use the mcp__gh_tooling__pr_view MCP tool instead.

Bad command detected: gh pr view 14642

Use pr_view with number, repo (or repository/owner+repo), and optional fields or comments parameters."
}

# Set the hook environment. Empty arguments leave the variable unset.
# Args: $1=GITHUB_MCP_HOST, $2=payload cwd, $3=CLAUDE_PROJECT_DIR
set_hook_env() {
    if [[ -n "$1" ]]; then export GITHUB_MCP_HOST="$1"; else unset GITHUB_MCP_HOST; fi
    if [[ -n "$2" ]]; then export HOOK_CWD="$2"; mkdir -p "$2"; else unset HOOK_CWD; fi
    if [[ -n "$3" ]]; then export CLAUDE_PROJECT_DIR="$3"; mkdir -p "$3"; else unset CLAUDE_PROJECT_DIR; fi
}

# bats test_tags=host,pi
@test "on pi the block message names the read tool as a codemode script calls it" {
    # Fails when the pi message keeps the Claude Code or Codex form, or the tool name in the
    # description is left bare, so the model has no call it can copy into a codemode script.
    set_hook_env "pi" "${BATS_TEST_TMPDIR}/pi-project" ""

    run_hook "check-gh-tools.sh" "gh pr view 14642"

    assert_failure 2
    assert_output "Call tools.mcp__gh_tooling__pr_view(...) from a codemode script instead.

Bad command detected: gh pr view 14642

Use tools.mcp__gh_tooling__pr_view(...) with number, repo (or repository/owner+repo), and optional fields or comments parameters."
}

# bats test_tags=host,pi
@test "on pi a compound tool argument names each tool as a codemode call and keeps parameter names" {
    # Fails when only the first side of "run_view or run_logs" is rewritten, or when a parameter
    # with an underscore (failed_only, max_lines) is mistaken for a tool name.
    set_hook_env "pi" "${BATS_TEST_TMPDIR}/pi-project" ""

    run_hook "check-gh-tools.sh" "gh run view 21534190745"

    assert_failure 2
    assert_line --index 0 "Call tools.mcp__gh_tooling__run_view(...) or tools.mcp__gh_tooling__run_logs(...) from a codemode script instead."
    assert_line --index 2 "Use tools.mcp__gh_tooling__run_view(...) for status summary or tools.mcp__gh_tooling__run_logs(...) (with failed_only and max_lines) for log output."
}

# bats test_tags=host,pi
@test "on pi a single-word tool argument becomes a codemode call while the same word in prose stays" {
    # Fails when the qualified single-word tool is left unrewritten, or when every occurrence of
    # the word search, including the parameter name, is turned into a call.
    set_hook_env "pi" "${BATS_TEST_TMPDIR}/pi-project" ""

    run_hook "check-gh-tools.sh" "gh search prs timeout --repo shopware/shopware"

    assert_failure 2
    assert_line --index 0 "Call tools.mcp__gh_tooling__search(...) from a codemode script instead."
    assert_line --index 2 "Use search with search, type (issues/prs), repo, state, and limit parameters."
}

# bats test_tags=host,pi
@test "on pi a block still exits 2 with the names unrewritten when the tool catalogs cannot be read" {
    # Fails when a catalog read failure escapes block_tool under set -e: pi lets a call through on
    # any exit other than 2, so the gh command would run.
    local plugin="${BATS_TEST_TMPDIR}/plugin"
    mkdir -p "${plugin}"
    cp -R "${PLUGIN_DIR}/hooks" "${SHARED_DIR}" "${plugin}/"
    set_hook_env "pi" "${BATS_TEST_TMPDIR}/pi-project" ""
    SCRIPTS_DIR="${plugin}/hooks/scripts"

    run_hook "check-gh-tools.sh" "gh pr view 14642"

    assert_failure 2
    assert_line --index 0 "Call mcp__gh_tooling__pr_view from a codemode script instead."
    assert_line --index 2 "Use pr_view with number, repo (or repository/owner+repo), and optional fields or comments parameters."
}

# ============================================================================
# Host resolution and config directory order
# ============================================================================

@test "pi prefers a .pi config over .claude and .codex configs" {
    local project="${BATS_TEST_TMPDIR}/pi-project"
    write_project_config "$project" ".pi" '{"enforce_mcp_tools": false}'
    write_project_config "$project" ".claude" '{"enforce_mcp_tools": true}'
    write_project_config "$project" ".codex" '{"enforce_mcp_tools": true}'
    set_hook_env "pi" "$project" ""

    run_hook "check-gh-tools.sh" "gh pr view 14642"

    assert_success
}
# GITHUB_MCP_HOST=pi or codex ignores a stale CLAUDE_PROJECT_DIR: the stale
# Claude project disables enforcement, while the payload project opts into API
# blocking. The hook must load the payload project's host config.
# Args: $1=GITHUB_MCP_HOST, $2=expected block message line
host_wins_over_stale_claude_project_dir() {
    local stale_project="${BATS_TEST_TMPDIR}/stale-claude-project"
    local payload_project="${BATS_TEST_TMPDIR}/payload-project"
    write_project_config "$stale_project" ".claude" '{"enforce_mcp_tools": false}'
    write_project_config "$payload_project" ".${1}" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    set_hook_env "$1" "$payload_project" "$stale_project"

    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/pulls/14642/files"

    assert_failure 2
    assert_line --index 0 "$2"
}

@test "GITHUB_MCP_HOST=pi beats a stale CLAUDE_PROJECT_DIR and uses the payload cwd config" {
    # Fails when an inherited PLUGIN_ROOT or CLAUDE_PROJECT_DIR overrides pi's explicit host.
    export PLUGIN_ROOT="${PLUGIN_DIR}"
    host_wins_over_stale_claude_project_dir pi \
        "Call tools.mcp__gh_tooling__pr_files(...) from a codemode script instead."
}

@test "GITHUB_MCP_HOST=codex beats a stale CLAUDE_PROJECT_DIR and uses the payload cwd config" {
    # Fails when Codex uses the stale config or recommends the pi codemode call.
    host_wins_over_stale_claude_project_dir codex \
        "Use the mcp__gh_tooling__pr_files MCP tool instead."
}

@test "Claude prefers a .pi config over the project-root config" {
    local project="${BATS_TEST_TMPDIR}/claude-project"
    write_project_config "$project" ".pi" '{"enforce_mcp_tools": false}'
    write_project_config "$project" "" '{"enforce_mcp_tools": true}'
    set_hook_env "" "" "$project"

    run_hook "check-gh-tools.sh" "gh pr view 14642"

    assert_success
}

# ============================================================================
# block_api_commands: true — blocks gh api endpoints with dedicated MCP tools
# ============================================================================

# bats test_tags=blocking,api
bats_test_function \
    --description "blocks gh api .../pulls/N/comments → suggests pr_comments" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/pulls/14642/comments --paginate" \
    "pr_comments"

bats_test_function \
    --description "blocks gh api .../pulls/N/reviews → suggests pr_reviews" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/pulls/14642/reviews" \
    "pr_reviews"

bats_test_function \
    --description "blocks gh api .../pulls/N/comments?per_page=100 → suggests pr_comments" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/pulls/14642/comments?per_page=100" \
    "pr_comments"

# comment_edit redirects: the method flag before or after the endpoint, and the
# reviews/ID PUT must not fall through to pr_reviews.
gh_api_edit_blocks() {
    gh_api_hook_blocks "$1" "comment_edit"
    refute_output --partial "pr_reviews"
}

bats_test_function \
    --description "blocks gh api -X PATCH .../issues/comments/ID → suggests comment_edit" \
    -- gh_api_edit_blocks \
    "gh api -X PATCH repos/shopware/shopware/issues/comments/2001 -f body=x"

bats_test_function \
    --description "blocks gh api .../pulls/comments/ID --method PATCH → suggests comment_edit" \
    -- gh_api_edit_blocks \
    "gh api repos/shopware/shopware/pulls/comments/1234567 --method PATCH -f body=x"

bats_test_function \
    --description "blocks gh api -X PUT .../pulls/N/reviews/ID → suggests comment_edit, not pr_reviews" \
    -- gh_api_edit_blocks \
    "gh api -X PUT repos/shopware/shopware/pulls/14642/reviews/777 -f body=x"

bats_test_function \
    --description "allows gh api .../pulls/N/reviews/ID -X GET with block_api_commands (no dedicated single-review tool)" \
    -- gh_api_hook_allows \
    "gh api repos/shopware/shopware/pulls/14642/reviews/777 -X GET"

bats_test_function \
    --description "blocks gh api .../pulls/N/files → suggests pr_files" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/pulls/13911/files" \
    "pr_files"

bats_test_function \
    --description "blocks gh api .../pulls/N/commits → suggests pr_commits" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/pulls/14642/commits" \
    "pr_commits"

bats_test_function \
    --description "blocks gh api .../actions/jobs/N/logs → suggests job_logs" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/actions/jobs/62056364818/logs" \
    "job_logs"

bats_test_function \
    --description "blocks gh api .../actions/jobs/N → suggests job_view" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/actions/jobs/62056364818" \
    "job_view"

bats_test_function \
    --description "blocks gh api .../check-runs/N/annotations → suggests job_annotations" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/check-runs/62056364818/annotations" \
    "job_annotations"

bats_test_function \
    --description "blocks gh api .../commits/SHA/pulls → suggests commit_pulls" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/commits/15a7c2bb86/pulls" \
    "commit_pulls"

bats_test_function \
    --description "blocks gh api .../releases/latest → suggests release_list" \
    -- gh_api_hook_blocks \
    "gh api repos/actions/checkout/releases/latest" \
    "release_list"

bats_test_function \
    --description "blocks gh api .../git/trees/... → suggests repo_tree" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/git/trees/main?recursive=1" \
    "repo_tree"

bats_test_function \
    --description "blocks gh api .../contents/... → suggests repo_tree or repo_file" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/contents/src/Core" \
    "mcp__plugin_github-mcp_gh-tooling__repo_tree or mcp__plugin_github-mcp_gh-tooling__repo_file"

# ============================================================================
# block_api_commands: true — gh api endpoints without a dedicated MCP tool
# are NOT blocked (covered only by the api escape-hatch tool)
# ============================================================================

# bats test_tags=allow,api
@test "allows gh api .../actions/runs/.../jobs with block_api_commands (no dedicated tool)" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/actions/runs/21534190745/jobs"
    assert_success
}

@test "allows gh api search/issues with block_api_commands (no dedicated tool)" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api search/issues -X GET -f q=repo:shopware/shopware"
    assert_success
}

@test "allows gh api .../issues/N/timeline with block_api_commands (no dedicated tool)" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/issues/8498/timeline"
    assert_success
}

@test "allows gh api .../pulls/N/reviews/ID/comments with block_api_commands (no dedicated tool)" {
    # Fails if the reviews pattern matches by prefix and blocks the comments of one review.
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/pulls/14642/reviews/777/comments --paginate"
    assert_success
}

bats_test_function \
    --description "allows gh api .../pulls/N/reviews/ID -X DELETE with block_api_commands (write method)" \
    -- gh_api_hook_allows \
    "gh api -X DELETE repos/shopware/shopware/pulls/14642/reviews/777"

bats_test_function \
    --description "allows gh api .../releases/123/assets with block_api_commands (no dedicated tool)" \
    -- gh_api_hook_allows \
    "gh api repos/shopware/shopware/releases/123/assets"

bats_test_function \
    --description "allows gh api .../releases with a field flag (gh submits a write)" \
    -- gh_api_hook_allows \
    "gh api repos/shopware/shopware/releases -f tag_name=v1"

bats_test_function \
    --description "allows gh api -X PUT .../contents/README.md with block_api_commands (write method)" \
    -- gh_api_hook_allows \
    "gh api -X PUT repos/shopware/shopware/contents/README.md -f message=update"

bats_test_function \
    --description "blocks gh api -X GET .../pulls/N/reviews with a field flag → suggests pr_reviews" \
    -- gh_api_hook_blocks \
    "gh api -X GET repos/shopware/shopware/pulls/14642/reviews -f per_page=100" \
    "pr_reviews"

bats_test_function \
    --description "blocks gh api .../releases/tags/TAG → suggests release_list" \
    -- gh_api_hook_blocks \
    "gh api repos/shopware/shopware/releases/tags/v1.0.0" \
    "release_list"

@test "blocks gh api .../pulls/N/comments in a command substitution → suggests pr_comments" {
    # Fails when the gh api rules read only top-level commands.
    gh_api_hook_blocks "ids=\$(gh api repos/shopware/shopware/pulls/14642/comments --jq '.[].id')" "pr_comments"
}

@test "blocks gh api .../pulls/N/reviews piped into jq -f → suggests pr_reviews" {
    # Fails when body flags are read from the whole command line, so jq's -f turns the GET
    # into a write that no read tool covers.
    gh_api_hook_blocks "gh api repos/shopware/shopware/pulls/14642/reviews | jq -f states.jq" "pr_reviews"
}

@test "blocks gh api with a combined -iq filter before the endpoint → suggests pr_comments" {
    # Fails when only the first argument that does not start with - is matched: here the filter.
    gh_api_hook_blocks "gh api -iq '.[].body' repos/shopware/shopware/pulls/14642/comments" "pr_comments"
}

# ============================================================================
# block_api_commands: false (default) — gh api calls pass through regardless
# ============================================================================

# bats test_tags=config,api
@test "allows gh api .../pulls/N/comments when block_api_commands is false (default)" {
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/pulls/14642/comments --paginate"
    assert_success
}

@test "allows gh api .../actions/jobs/N/logs when block_api_commands is false (default)" {
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/actions/jobs/62056364818/logs"
    assert_success
}

@test "allows gh api .../commits/SHA when block_api_commands is false (default)" {
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/commits/15a7c2bb86"
    assert_success
}

@test "allows gh api .../commits/SHA with block_api_commands (no dedicated MCP tool; use git show instead)" {
    setup_config "gh-tooling" '{"enforce_mcp_tools": true, "block_api_commands": true}'
    run_hook "check-gh-tools.sh" "gh api repos/shopware/shopware/commits/15a7c2bb86"
    assert_success
}

# bats test_tags=config
@test "a malformed config fails closed instead of falling back to enforcement defaults" {
    setup_config "gh-tooling" '{not json'
    run_hook "check-gh-tools.sh" "gh pr view 14642"
    assert_failure 2
    assert_output --partial "cannot read config"
}

@test "Claude hook suggestions qualify every tool in an or-list" {
    run_hook "check-gh-tools.sh" "gh run view 21534190745"
    assert_failure 2
    assert_output --partial "Use the mcp__plugin_github-mcp_gh-tooling__run_view or mcp__plugin_github-mcp_gh-tooling__run_logs MCP tool instead."
}
