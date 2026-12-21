#!/bin/bash
# Git fixture builders, runners and oracles for linked-worktree config
# resolution tests. Load after test_helper/common_setup.

# The resolver module under test lives with the plugin's shared shell code.
RESOLVER_FILE="${SHARED_DIR}/config-resolve.sh"

# Runtime config file name used by the servers and hooks.
FX_CONFIG_NAME=".mcp-gh-tooling.json"

# Per-test sandbox paths and state set by isolate_git.
FX_PHYSICAL_TMP=""
FX_ROOT=""
FX_LOGICAL_ROOT=""
FX_CWD=""
FX_GIT_BIN=""
FX_GIT_LOG=""
FX_REGISTRY_LOOKUPS_FILE=""
FX_REAL_GIT=""
FX_PLUGIN_COPY=""
FX_GH_BIN=""
FX_GH_LOG=""

#######################################
# Isolate git and the fixture from the developer environment and create the
# per-test sandbox directories.
# Globals:
#   BATS_TEST_TMPDIR (read); FX_* sandbox paths (set)
#######################################
isolate_git() {
    local git_env local_envs

    FX_PHYSICAL_TMP=$(cd "${BATS_TEST_TMPDIR}" && pwd -P) || fail "isolate_git: cannot resolve ${BATS_TEST_TMPDIR}"
    FX_ROOT="${FX_PHYSICAL_TMP}/fixtures"
    FX_LOGICAL_ROOT="${FX_PHYSICAL_TMP}/fixtures-logical"
    FX_CWD="${FX_PHYSICAL_TMP}/outside"
    FX_GIT_BIN="${FX_PHYSICAL_TMP}/git-bin"
    FX_GIT_LOG="${FX_PHYSICAL_TMP}/git.log"
    FX_REGISTRY_LOOKUPS_FILE="${FX_PHYSICAL_TMP}/registry-lookups"
    FX_PLUGIN_COPY="${FX_PHYSICAL_TMP}/plugin-copy"
    FX_GH_BIN="${FX_PHYSICAL_TMP}/gh-bin"
    FX_GH_LOG="${FX_PHYSICAL_TMP}/gh.log"

    export HOME="${FX_PHYSICAL_TMP}/home"
    export XDG_CONFIG_HOME="${HOME}/.config"
    mkdir -p "${HOME}" "${XDG_CONFIG_HOME}" "${FX_ROOT}" "${FX_CWD}" || fail "isolate_git: cannot create sandbox directories"
    ln -s "${FX_ROOT}" "${FX_LOGICAL_ROOT}" || fail "isolate_git: cannot create logical root link"

    export GIT_CONFIG_GLOBAL=/dev/null
    export GIT_CONFIG_NOSYSTEM=1
    export LC_ALL=C
    export GIT_AUTHOR_NAME="Fixture Author"
    export GIT_AUTHOR_EMAIL="fixture.example.invalid"
    export GIT_COMMITTER_NAME="Fixture Committer"
    export GIT_COMMITTER_EMAIL="fixture.example.invalid"
    export GIT_CEILING_DIRECTORIES="${FX_PHYSICAL_TMP}"

    local_envs=$(git rev-parse --local-env-vars) || fail "isolate_git: cannot list git local environment variables"
    while IFS= read -r git_env; do
        if [[ -n "${git_env}" ]]; then
            unset "${git_env}"
        fi
    done <<< "${local_envs}"
    # git init and clone read GIT_TEMPLATE_DIR, which --local-env-vars omits.
    unset GIT_TEMPLATE_DIR
}

#######################################
# Print the relative path from one absolute directory to another.
# Arguments:
#   $1 from directory, $2 to directory
# Outputs:
#   Relative path on stdout.
#######################################
_fx_relpath() {
    local from="${1%/}"
    local to="${2%/}"
    local rel=""
    local parent

    while [[ "${from}" != "${to}" ]]; do
        if [[ "${to}" == "${from}/"* ]]; then
            if [[ -z "${rel}" ]]; then
                printf '%s\n' "${to#"${from}/"}"
            else
                printf '%s\n' "${rel}/${to#"${from}/"}"
            fi
            return 0
        fi
        parent=$(dirname "${from}") || return 1
        if [[ "${parent}" == "${from}" ]]; then
            return 1
        fi
        from="${parent}"
        if [[ -z "${rel}" ]]; then
            rel=".."
        else
            rel="../${rel}"
        fi
    done
    printf '%s\n' "${rel:-.}"
}

#######################################
# Create a repository with a seed commit and a sub/dir directory.
# Arguments:
#   $1 repository directory
#######################################
make_repo() {
    local repo="$1"
    mkdir -p "${repo}" || fail "make_repo: cannot create ${repo}"
    git -C "${repo}" init -q || fail "make_repo: git init failed in ${repo}"
    _fx_seed_repo "${repo}"
}

#######################################
# Create a repository whose git directory lives outside its work tree, so the
# work tree holds a .git file.
# Arguments:
#   $1 work tree directory, $2 git directory
#######################################
make_separate_git_dir_repo() {
    local repo="$1"
    local git_dir="$2"
    mkdir -p "${repo}" "$(dirname "${git_dir}")" || fail "make_separate_git_dir_repo: cannot create ${repo}"
    git init -q --separate-git-dir "${git_dir}" "${repo}" || fail "make_separate_git_dir_repo: git init failed in ${repo}"
    _fx_seed_repo "${repo}"
}

#######################################
# Commit a seed file in a fresh repository and create its sub/dir directory.
# Arguments:
#   $1 repository directory
#######################################
_fx_seed_repo() {
    local repo="$1"
    printf 'seed\n' > "${repo}/README.md" || fail "_fx_seed_repo: cannot write README in ${repo}"
    git -C "${repo}" add README.md || fail "_fx_seed_repo: git add failed in ${repo}"
    git -C "${repo}" commit -q -m seed || fail "_fx_seed_repo: git commit failed in ${repo}"
    mkdir -p "${repo}/sub/dir" || fail "_fx_seed_repo: cannot create sub/dir in ${repo}"
}

#######################################
# Add a detached linked worktree and optionally rewrite its .git file and its
# admin directory's gitdir backlink to relative pointers.
# Arguments:
#   $1 repository directory, $2 worktree directory, $3 abs or rel
#######################################
_fx_add_worktree() {
    local repo="$1"
    local wt="$2"
    local pointer="${3:-abs}"
    local admin rel

    mkdir -p "$(dirname "${wt}")" || fail "_fx_add_worktree: cannot create parent of ${wt}"
    git -C "${repo}" worktree add -q --detach "${wt}" || fail "_fx_add_worktree: git worktree add failed for ${wt}"
    mkdir -p "${wt}/sub/dir" || fail "_fx_add_worktree: cannot create sub/dir in ${wt}"
    if [[ "${pointer}" == "rel" ]]; then
        admin=$(git -C "${wt}" rev-parse --absolute-git-dir) || fail "_fx_add_worktree: cannot read git dir of ${wt}"
        rel=$(_fx_relpath "${wt}" "${admin}") || fail "_fx_add_worktree: cannot compute relative gitdir for ${wt}"
        printf 'gitdir: %s\n' "${rel}" > "${wt}/.git" || fail "_fx_add_worktree: cannot rewrite ${wt}/.git"
        rel=$(_fx_relpath "${admin}" "${wt}") || fail "_fx_add_worktree: cannot compute relative backlink for ${wt}"
        printf '%s/.git\n' "${rel}" > "${admin}/gitdir" || fail "_fx_add_worktree: cannot rewrite ${admin}/gitdir"
    fi
}

#######################################
# Add a detached linked worktree to a repository.
# Arguments:
#   $1 repository directory, $2 worktree directory, $3 abs or rel (default abs)
#######################################
add_linked_worktree() {
    _fx_add_worktree "$1" "$2" "${3:-abs}"
}

#######################################
# Create a bare repository with a linked worktree.
# Arguments:
#   $1 bare repository directory, $2 worktree directory, $3 abs or rel (default abs)
#######################################
make_bare_with_worktree() {
    local bare="$1"
    local wt="$2"
    local pointer="${3:-abs}"
    local seed="${bare}.seed"

    make_repo "${seed}"
    mkdir -p "$(dirname "${bare}")" || fail "make_bare_with_worktree: cannot create parent of ${bare}"
    git clone -q --bare "${seed}" "${bare}" || fail "make_bare_with_worktree: git clone --bare failed for ${bare}"
    rm -rf "${seed}" || fail "make_bare_with_worktree: cannot remove seed repository"
    _fx_add_worktree "${bare}" "${wt}" "${pointer}"
}

#######################################
# Create a superproject with a submodule checked out at a relative path.
# Arguments:
#   $1 superproject directory, $2 submodule relative path
#######################################
make_submodule() {
    local super_dir="$1"
    local sub_path="$2"
    local source_repo="${super_dir}.subsource"

    make_repo "${super_dir}"
    make_repo "${source_repo}"
    git -C "${super_dir}" -c protocol.file.allow=always submodule add -q "${source_repo}" "${sub_path}" || fail "make_submodule: git submodule add failed in ${super_dir}"
    git -C "${super_dir}" commit -q -m "add submodule" || fail "make_submodule: commit failed in ${super_dir}"
    mkdir -p "${super_dir}/${sub_path}/sub/dir" || fail "make_submodule: cannot create submodule sub/dir"
}

#######################################
# Create a superproject with an old-form submodule whose checkout holds an
# embedded .git directory instead of a gitfile.
# Arguments:
#   $1 superproject directory, $2 submodule relative path
#######################################
make_old_form_submodule() {
    local super_dir="$1"
    local sub_path="$2"
    local sub_dir="${super_dir}/${sub_path}"
    local module_git_dir="${super_dir}/.git/modules/${sub_path}"

    make_submodule "${super_dir}" "${sub_path}"
    rm -f "${sub_dir}/.git" || fail "make_old_form_submodule: cannot remove ${sub_dir}/.git"
    mv "${module_git_dir}" "${sub_dir}/.git" || fail "make_old_form_submodule: cannot move ${module_git_dir}"
    git config --file "${sub_dir}/.git/config" --unset core.worktree || fail "make_old_form_submodule: cannot clear core.worktree in ${sub_dir}/.git/config"
}

#######################################
# Create a forged directory whose .git file points at a real worktree's gitdir.
# Arguments:
#   $1 forged directory, $2 real worktree directory
#######################################
forge_worktree() {
    local forged="$1"
    local source_wt="$2"
    local gitdir

    gitdir=$(git -C "${source_wt}" rev-parse --absolute-git-dir) || fail "forge_worktree: cannot read git dir of ${source_wt}"
    mkdir -p "${forged}" || fail "forge_worktree: cannot create ${forged}"
    printf 'gitdir: %s\n' "${gitdir}" > "${forged}/.git" || fail "forge_worktree: cannot write ${forged}/.git"
    mkdir -p "${forged}/sub/dir" || fail "forge_worktree: cannot create sub/dir in ${forged}"
}

#######################################
# Create a symbolic link, creating its parent directory first.
# Arguments:
#   $1 target path, $2 link path
#######################################
link_path() {
    local target="$1"
    local link="$2"

    mkdir -p "$(dirname "${link}")" || fail "link_path: cannot create parent of ${link}"
    ln -s "${target}" "${link}" || fail "link_path: cannot link ${link} to ${target}"
}

#######################################
# Write an arbitrary config file, creating its parent directory first.
# Arguments:
#   $1 config path, $2 JSON content
#######################################
write_config() {
    local path="$1"
    local content="$2"

    mkdir -p "$(dirname "${path}")" || fail "write_config: cannot create parent of ${path}"
    printf '%s\n' "${content}" > "${path}" || fail "write_config: cannot write ${path}"
}

#######################################
# Write a config whose marker label and flags are observable in every entry
# point.
# Arguments:
#   $1 config path, $2 marker word (letters, digits, hyphens)
#######################################
write_marker_config() {
    local path="$1"
    local marker="${2:-marker}"
    local content

    content=$(printf '{\n  "enforce_mcp_tools": true,\n  "block_api_commands": true,\n  "block_api_tool_read": true,\n  "enable_write_server": true,\n  "labels": {"marker-%s": "fixture marker"}\n}' "${marker}") || fail "write_marker_config: cannot build config content"
    write_config "${path}" "${content}"
}

#######################################
# Run the resolver in a fresh strict bash from an unrelated working directory.
# Arguments:
#   $1 anchor directory, $2 active host, $3 config file name (default: FX_CONFIG_NAME)
# Globals:
#   RESOLVER_FILE, FX_CWD (read); status, output, stderr (set by run)
#######################################
run_resolver() {
    run_resolver_env "$1" "${2:-}" "${3:-${FX_CONFIG_NAME}}"
}

#######################################
# Run the resolver like run_resolver with extra environment assignments set for
# the resolver process only.
# Arguments:
#   $1 anchor directory, $2 active host, $3 config file name, remaining: VAR=value
#######################################
run_resolver_env() {
    local anchor="$1"
    local host="$2"
    local name="$3"
    shift 3

    run --separate-stderr env "$@" bash -c '
        set -euo pipefail
        cd "$5" || exit 9
        source "$1"
        github_mcp_resolve_config "$2" "$3" "$4"
    ' _ "${RESOLVER_FILE}" "${anchor}" "${host}" "${name}" "${FX_CWD}"
}

#######################################
# Assert the resolver selected the expected path.
# Arguments:
#   $1 expected path
#######################################
assert_resolved_to() {
    local expected="$1"

    [[ "${status}" -eq 0 ]] || fail "expected resolver status 0, got ${status}; stdout: ${output}; stderr: ${stderr}"
    [[ -z "${stderr}" ]] || fail "expected silent resolver stderr, got: ${stderr}"
    [[ -n "${output}" ]] || fail "expected a selected path on stdout"
    [[ "${output}" -ef "${expected}" ]] || fail "expected resolver to select ${expected}, got: ${output}"
}

#######################################
# Assert the resolver found no config and stayed silent.
#######################################
assert_resolved_nothing() {
    [[ "${status}" -eq 1 ]] || fail "expected resolver status 1, got ${status}; stdout: ${output}; stderr: ${stderr}"
    [[ -z "${output}" ]] || fail "expected no resolver stdout, got: ${output}"
    [[ -z "${stderr}" ]] || fail "expected silent resolver stderr, got: ${stderr}"
}

#######################################
# Assert the resolver reported a missing override without printing a path.
#######################################
assert_resolved_missing_override() {
    [[ "${status}" -eq 2 ]] || fail "expected resolver status 2 for missing override, got ${status}; stdout: ${output}; stderr: ${stderr}"
    [[ -z "${stderr}" ]] || fail "expected silent resolver stderr, got: ${stderr}"
    [[ -z "${output}" ]] || fail "expected no resolver stdout for missing override, got: ${output}"
}

#######################################
# Create the per-test plugin copy and gh stub used by server_exchange.
#######################################
_fx_ensure_server_copy() {
    if [[ ! -d "${FX_PLUGIN_COPY}" ]]; then
        cp -R "${PLUGIN_DIR}" "${FX_PLUGIN_COPY}" || fail "_fx_ensure_server_copy: cannot copy plugin to ${FX_PLUGIN_COPY}"
        mkdir -p "${FX_GH_BIN}" || fail "_fx_ensure_server_copy: cannot create ${FX_GH_BIN}"
        cat > "${FX_GH_BIN}/gh" <<'STUB' || fail "_fx_ensure_server_copy: cannot write gh stub"
#!/bin/bash
if [[ "$*" == "api --help" ]]; then
    exit 0
fi
printf '%s\n' "$*" >> "${FX_GH_LOG}"
printf '%s\n' '{"stub": "answered"}'
STUB
        chmod +x "${FX_GH_BIN}/gh" || fail "_fx_ensure_server_copy: cannot make gh stub executable"
        : > "${FX_GH_LOG}" || fail "_fx_ensure_server_copy: cannot create gh log"
    fi
}

#######################################
# Send initialize and one method to a copied MCP server, with a stub gh on PATH.
# Arguments:
#   $1 read or write, $2 method, $3 params JSON ("" for none), $4 process cwd
#   remaining: VAR=value assignments
# Globals:
#   FX_PLUGIN_COPY, FX_GH_BIN, FX_GH_LOG (read); status, output, stderr (set by run)
#######################################
server_exchange() {
    local server="$1"
    local method="$2"
    local params="$3"
    local cwd="$4"
    shift 4
    local -a env_args=()
    while (( $# )); do
        env_args+=("$1")
        shift
    done
    local script="${FX_PLUGIN_COPY}/mcp-server-gh/server-${server}.sh"
    local requests

    _fx_ensure_server_copy
    requests=$(jsonrpc_request "initialize" 1) || fail "server_exchange: cannot build initialize request"
    requests+=$'\n'
    if [[ -n "${params}" ]]; then
        requests+=$(jsonrpc_request "${method}" 2 "${params}") || fail "server_exchange: cannot build ${method} request"
    else
        requests+=$(jsonrpc_request "${method}" 2) || fail "server_exchange: cannot build ${method} request"
    fi
    : > "${FX_GH_LOG}" || fail "server_exchange: cannot clear gh log"

    run --separate-stderr env -u GITHUB_MCP_HOST -u CLAUDE_PROJECT_DIR -u MCP_GH_TOOLING_CONFIG -u PROJECT_ROOT -u MCP_EXTRA_LOG_FILE \
        PATH="${FX_GH_BIN}:${PATH}" FX_GH_LOG="${FX_GH_LOG}" "${env_args[@]}" \
        bash -c '
            cd "$1" || exit 9
            set -o pipefail
            printf "%s\n" "$2" | bash "$3" | tail -1
        ' _ "${cwd}" "${requests}" "${script}"
}

#######################################
# Run a hook script from an unrelated process cwd with host, config and anchor
# variables unset unless passed explicitly.
# Arguments:
#   $1 hook script, $2 process cwd, $3 payload JSON, remaining: VAR=value assignments
# Globals:
#   FX_CWD (read by callers); status, output, stderr (set by run)
#######################################
run_script_in() {
    local script="$1"
    local cwd="$2"
    local payload="$3"
    shift 3
    local -a env_args=()
    while (( $# )); do
        env_args+=("$1")
        shift
    done

    run --separate-stderr env -u GITHUB_MCP_HOST -u CLAUDE_PROJECT_DIR -u MCP_GH_TOOLING_CONFIG -u PROJECT_ROOT -u CODEX_PROJECT_DIR -u HOOK_CWD \
        "${env_args[@]}" bash -c '
            cd "$1" || exit 9
            printf "%s" "$2" | bash "$3"
        ' _ "${cwd}" "${payload}" "${script}"
}

#######################################
# Install a PATH git wrapper that records argv and counts worktree list calls.
# Globals:
#   FX_GIT_BIN, FX_GIT_LOG, FX_REGISTRY_LOOKUPS_FILE, FX_REAL_GIT, PATH (set)
#######################################
install_git_logger() {
    if [[ -z "${FX_REAL_GIT}" ]]; then
        FX_REAL_GIT=$(command -v git) || fail "install_git_logger: git not found"
    fi
    mkdir -p "${FX_GIT_BIN}" || fail "install_git_logger: cannot create ${FX_GIT_BIN}"
    : > "${FX_GIT_LOG}" || fail "install_git_logger: cannot create git log"
    : > "${FX_REGISTRY_LOOKUPS_FILE}" || fail "install_git_logger: cannot create registry lookup log"
    cat > "${FX_GIT_BIN}/git" <<'WRAPPER' || fail "install_git_logger: cannot write git wrapper"
#!/bin/bash
printf '%s\n' "$*" >> "${FX_GIT_LOG}"
previous=""
for argument in "$@"; do
    if [[ "${previous}" == "worktree" && "${argument}" == "list" ]]; then
        printf 'worktree list\n' >> "${FX_REGISTRY_LOOKUPS_FILE}"
        break
    fi
    previous="${argument}"
done
exec "${FX_REAL_GIT}" "$@"
WRAPPER
    chmod +x "${FX_GIT_BIN}/git" || fail "install_git_logger: cannot make git wrapper executable"
    export FX_REAL_GIT FX_GIT_LOG FX_REGISTRY_LOOKUPS_FILE
    export PATH="${FX_GIT_BIN}:${PATH}"
}

#######################################
# Write a git stub that exits with a fixed status, standing in for a missing
# git or a git refusal. Callers put FX_GIT_BIN first on the resolver's PATH.
# Arguments:
#   $1 exit status
# Globals:
#   FX_GIT_BIN (read)
#######################################
make_failing_git() {
    local exit_status="$1"

    mkdir -p "${FX_GIT_BIN}" || fail "make_failing_git: cannot create ${FX_GIT_BIN}"
    printf '#!/bin/bash\nexit %s\n' "${exit_status}" > "${FX_GIT_BIN}/git" || fail "make_failing_git: cannot write git stub"
    chmod +x "${FX_GIT_BIN}/git" || fail "make_failing_git: cannot make git stub executable"
}

#######################################
# Clear the git logger and registry lookup log.
#######################################
reset_git_log() {
    : > "${FX_GIT_LOG}" || fail "reset_git_log: cannot clear git log"
    : > "${FX_REGISTRY_LOOKUPS_FILE}" || fail "reset_git_log: cannot clear registry lookup log"
}

#######################################
# Print the number of worktree list registry lookups since the last reset.
#######################################
registry_lookups() {
    if [[ -f "${FX_REGISTRY_LOOKUPS_FILE}" ]]; then
        wc -l < "${FX_REGISTRY_LOOKUPS_FILE}" | tr -d '[:space:]'
    else
        printf '0\n'
    fi
}

#######################################
# Assert the resolver invoked git at least once.
#######################################
assert_git_ran() {
    [[ -s "${FX_GIT_LOG}" ]] || fail "expected the resolver to invoke git"
}

#######################################
# Digest git repository config, worktree admin files and worktree .git files,
# and assert no relative worktree git options were written.
# Arguments:
#   $1 repository directory, remaining: worktree directories
# Outputs:
#   Digest on stdout.
#######################################
metadata_digest() {
    local repo="$1"
    shift
    local config="${repo}/.git/config"
    local wt

    [[ -f "${config}" ]] || { fail "metadata_digest: missing ${config}"; return 1; }
    if grep -qiE 'relativeworktrees|userelativepaths' "${config}"; then
        fail "metadata_digest: repository config sets relative worktree options: ${config}"
        return 1
    fi
    for wt in "$@"; do
        [[ -f "${wt}/.git" ]] || { fail "metadata_digest: missing ${wt}/.git"; return 1; }
    done

    {
        printf '%s\n' "${config}"
        cksum < "${config}"
        if [[ -d "${repo}/.git/worktrees" ]]; then
            find "${repo}/.git/worktrees" -type f -print | LC_ALL=C sort | while IFS= read -r file; do
                printf '%s\n' "${file}"
                cksum < "${file}"
            done
        fi
        for wt in "$@"; do
            printf '%s\n' "${wt}/.git"
            cksum < "${wt}/.git"
        done
    } | cksum
}

#######################################
# Assert every entry point selects the marker config with its label and flags.
# Args: $1 marker word, $2 workdir, $3 host (claude/pi/codex), remaining VAR=value
# An empty host or claude leaves GITHUB_MCP_HOST unset.
#######################################
assert_entry_points_select() {
    local marker="$1"
    local workdir="$2"
    local host="$3"
    shift 3
    local -a env_args=()
    if [[ "${host}" == "pi" || "${host}" == "codex" ]]; then
        env_args+=("GITHUB_MCP_HOST=${host}")
    fi
    while (( $# )); do
        env_args+=("$1")
        shift
    done
    local read_params write_params payload read_text context
    local expected_label="- marker-${marker}: fixture marker"

    read_params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "assert_entry_points_select: cannot build read params"
    server_exchange read tools/call "${read_params}" "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "read server failed for marker ${marker} (status ${status}): ${stderr}"
    [[ "$(printf '%s\n' "${output}" | jq -r '.result.isError // false' 2>/dev/null)" == "true" ]] || fail "read server did not enforce block_api_tool_read for marker ${marker}: ${output}"
    read_text=$(printf '%s\n' "${output}" | jq -r '.result.content[0].text // empty' 2>/dev/null) || fail "read server response not parseable for marker ${marker}"
    [[ "${read_text}" == *pr_comments* ]] || fail "read server block message did not mention pr_comments for marker ${marker}: ${read_text}"

    server_exchange write tools/list '{}' "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "write server failed for marker ${marker} (status ${status}): ${stderr}"
    local tool_count
    tool_count=$(printf '%s\n' "${output}" | jq -r '.result.tools | length' 2>/dev/null) || fail "write server response not parseable for marker ${marker}"
    [[ "${tool_count}" -gt 0 ]] || fail "write server found no tools for marker ${marker}"

    payload=$(jq -nc --arg cwd "${workdir}" '{cwd: $cwd}') || fail "assert_entry_points_select: cannot build session payload"
    run_script_in "${SESSION_SCRIPT}" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "session-start failed for marker ${marker} (status ${status}): ${stderr}"
    context=$(printf '%s\n' "${output}" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null) || fail "session-start output not parseable for marker ${marker}: ${output}"
    [[ "${context}" == *"${expected_label}"* ]] || fail "session-start did not load marker ${marker}: ${output}"

    payload=$(jq -nc --arg cwd "${workdir}" --arg cmd "gh api repos/owner/repo/pulls/1/comments" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "assert_entry_points_select: cannot build check-gh payload"
    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 2 ]] || fail "check-gh-tools did not block for marker ${marker} (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_comments* ]] || fail "check-gh-tools block message lacked pr_comments for marker ${marker}: ${stderr}"

    payload=$(jq -nc --arg cwd "${workdir}" '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "assert_entry_points_select: cannot build check-api payload"
    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 2 ]] || fail "check-api-tools did not block for marker ${marker} (status ${status}): ${stderr}"
    [[ "${stderr}" == *pr_comments* ]] || fail "check-api-tools block message lacked pr_comments for marker ${marker}: ${stderr}"
}

#######################################
# Assert every entry point behaves as having no config, so a present decoy
# marker config was not selected.
# Args: $1 marker word, $2 workdir, $3 host (claude/pi/codex), remaining VAR=value
#######################################
assert_entry_points_no_config() {
    local marker="$1"
    local workdir="$2"
    local host="$3"
    shift 3
    local -a env_args=()
    if [[ "${host}" == "pi" || "${host}" == "codex" ]]; then
        env_args+=("GITHUB_MCP_HOST=${host}")
    fi
    while (( $# )); do
        env_args+=("$1")
        shift
    done
    local read_params write_params payload context

    read_params=$(jq -nc '{name: "api_read", arguments: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "assert_entry_points_no_config: cannot build read params"
    server_exchange read tools/call "${read_params}" "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "read server failed for ${workdir} (status ${status}): ${stderr}"
    [[ "$(printf '%s\n' "${output}" | jq -r '.result.isError // false' 2>/dev/null)" == "false" ]] || fail "read server loaded decoy marker ${marker} for ${workdir}: ${output}"
    grep -qF "repos/owner/repo/pulls/1/comments" "${FX_GH_LOG}" || fail "read server did not run api_read for ${workdir}"

    server_exchange write tools/list '{}' "${workdir}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "write server failed for ${workdir} (status ${status}): ${stderr}"
    printf '%s\n' "${output}" | jq -e '.result.tools == []' >/dev/null || fail "write server loaded decoy marker ${marker} for ${workdir}: ${output}"

    payload=$(jq -nc --arg cwd "${workdir}" '{cwd: $cwd}') || fail "assert_entry_points_no_config: cannot build session payload"
    run_script_in "${SESSION_SCRIPT}" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "session-start failed for ${workdir} (status ${status}): ${stderr}"
    context=$(printf '%s\n' "${output}" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null) || fail "session-start output not parseable for ${workdir}: ${output}"
    [[ -n "${context}" ]] || fail "session-start emitted no context for ${workdir}"
    [[ "${context}" != *"marker-${marker}"* ]] || fail "session-start loaded decoy marker ${marker} for ${workdir}"

    payload=$(jq -nc --arg cwd "${workdir}" --arg cmd "gh api repos/owner/repo/pulls/1/comments" '{cwd: $cwd, tool_input: {command: $cmd}}') || fail "assert_entry_points_no_config: cannot build check-gh payload"
    run_script_in "${SCRIPTS_DIR}/check-gh-tools.sh" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "check-gh-tools blocked for ${workdir} as if it loaded decoy marker ${marker} (status ${status}): ${stderr}"

    payload=$(jq -nc --arg cwd "${workdir}" '{cwd: $cwd, tool_name: "mcp__gh_tooling__api_read", tool_input: {endpoint: "repos/owner/repo/pulls/1/comments"}}') || fail "assert_entry_points_no_config: cannot build check-api payload"
    run_script_in "${SCRIPTS_DIR}/check-api-tools.sh" "${workdir}" "${payload}" "${env_args[@]}"
    [[ "${status}" -eq 0 ]] || fail "check-api-tools blocked for ${workdir} as if it loaded decoy marker ${marker} (status ${status}): ${stderr}"
}
