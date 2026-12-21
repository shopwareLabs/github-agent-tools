#!/usr/bin/env bats
# bats file_tags=github-mcp,linked-worktree,resolver
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/config_fixtures'

setup() {
    isolate_git
}

@test "linked worktrees with absolute and relative gitdir pointers and backlinks inherit the main config" {
    # Fails when the resolver skips main-checkout fallback or rejects a relative gitdir pointer or admin gitdir backlink.
    local repo="${FX_ROOT}/repo"
    local wt_abs="${FX_ROOT}/wt-abs"
    local wt_rel="${FX_ROOT}/wt-rel"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    write_config "${main_config}" '{}'
    add_linked_worktree "${repo}" "${wt_abs}" abs
    add_linked_worktree "${repo}" "${wt_rel}" rel

    run_resolver "${wt_abs}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${wt_rel}" claude
    assert_resolved_to "${main_config}"
}

assert_host_directory_order() {
    local host="$1"
    local repo="${FX_ROOT}/priority-${host}"
    local wt="${FX_ROOT}/priority-${host}-wt"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${repo}/.codex/${FX_CONFIG_NAME}" '{}'
    write_config "${repo}/.pi/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt}" "${host}"
    assert_resolved_to "${repo}/.${host}/${FX_CONFIG_NAME}"
}

@test "host directory order starts with claude during main-checkout fallback" {
    # Fails when the resolver reorders host directories or drops the active .claude directory.
    assert_host_directory_order claude
}

@test "host directory order starts with pi during main-checkout fallback" {
    # Fails when a fixed host directory order picks .claude before the active .pi directory.
    assert_host_directory_order pi
}

@test "host directory order starts with codex during main-checkout fallback" {
    # Fails when a fixed host directory order picks .claude before the active .codex directory.
    assert_host_directory_order codex
}

@test "host directories outrank editor directories which outrank the project root" {
    # Fails when the resolver searches the project root before editors or editors before host dirs.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local host_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local editor_config="${repo}/.zed/${FX_CONFIG_NAME}"
    local root_config="${repo}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    write_config "${host_config}" '{}'
    write_config "${editor_config}" '{}'
    write_config "${root_config}" '{}'
    add_linked_worktree "${repo}" "${wt}" abs

    run_resolver "${wt}" claude
    assert_resolved_to "${host_config}"

    rm -f "${host_config}" || fail "cannot remove host config"
    run_resolver "${wt}" claude
    assert_resolved_to "${editor_config}"

    rm -f "${editor_config}" || fail "cannot remove editor config"
    run_resolver "${wt}" claude
    assert_resolved_to "${root_config}"
}

assert_editor_priority() {
    local expected="$1"
    shift
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local editor

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    for editor in "$@"; do
        write_config "${repo}/${editor}/${FX_CONFIG_NAME}" '{}'
    done

    run_resolver "${wt}" claude
    assert_resolved_to "${repo}/${expected}/${FX_CONFIG_NAME}"
}

@test "editor directories prefer .zed over lower-priority editors" {
    # Fails when .zed is dropped or another editor directory is searched before it.
    assert_editor_priority .zed .zed .windsurf .kiro .cursor .cline .amazonq .aiassistant
}

@test "editor directories prefer .windsurf over lower-priority editors" {
    # Fails when .windsurf is dropped or a lower-priority editor directory is searched before it.
    assert_editor_priority .windsurf .windsurf .kiro .cursor .cline .amazonq .aiassistant
}

@test "editor directories prefer .kiro over lower-priority editors" {
    # Fails when .kiro is dropped or a lower-priority editor directory is searched before it.
    assert_editor_priority .kiro .kiro .cursor .cline .amazonq .aiassistant
}

@test "editor directories prefer .cursor over lower-priority editors" {
    # Fails when .cursor is dropped or a lower-priority editor directory is searched before it.
    assert_editor_priority .cursor .cursor .cline .amazonq .aiassistant
}

@test "editor directories prefer .cline over lower-priority editors" {
    # Fails when .cline is dropped or a lower-priority editor directory is searched before it.
    assert_editor_priority .cline .cline .amazonq .aiassistant
}

@test "editor directories prefer .amazonq over lower-priority editors" {
    # Fails when .amazonq is dropped or .aiassistant is searched before it.
    assert_editor_priority .amazonq .amazonq .aiassistant
}

@test "editor directories select .aiassistant when only its config exists" {
    # Fails when .aiassistant is omitted from editor-directory search.
    assert_editor_priority .aiassistant .aiassistant
}

@test "a worktree root config beats a higher-priority main host-directory config" {
    # Fails when main-worktree locations are appended to the worktree search loop instead of searched separately.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    write_config "${wt_config}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
}

@test "a malformed worktree config is selected and suppresses main fallback" {
    # Fails when the resolver parses the worktree file before deciding it exists and falls back to main.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{"enable_write_server": true}'
    write_config "${wt_config}" '{not json'

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
}

@test "a write-disabled worktree config is selected over a main enabled config" {
    # Fails when the resolver inspects enable_write_server instead of selecting the worktree file.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{"enable_write_server": true}'
    write_config "${wt_config}" '{"enable_write_server": false}'

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
}

@test "a worktree subdirectory anchor loads the worktree's own config through a relative gitdir pointer" {
    # Fails when the anchor is not normalized to the worktree root, a relative gitdir pointer is mishandled, or the subdirectory decoy config is selected.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"
    local decoy="${wt}/sub/dir/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" rel
    write_config "${main_config}" '{}'
    write_config "${wt_config}" '{}'
    write_config "${decoy}" '{}'

    run_resolver "${wt}/sub/dir" claude
    assert_resolved_to "${wt_config}"
}

@test "a worktree subdirectory anchor with an absolute gitdir pointer inherits the main config when the worktree has none" {
    # Fails when a subdirectory anchor is treated as a worktree root, misses fallback, or selects the subdirectory decoy config instead of the main config.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local decoy="${wt}/sub/dir/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    write_config "${decoy}" '{}'

    run_resolver "${wt}/sub/dir" claude
    assert_resolved_to "${main_config}"
}

@test "a sibling worktree's config is never read during fallback" {
    # Fails when fallback searches sibling worktrees instead of only the main checkout root.
    local repo="${FX_ROOT}/repo"
    local wt_a="${FX_ROOT}/wt-a"
    local wt_b="${FX_ROOT}/wt-b"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt_a}" abs
    add_linked_worktree "${repo}" "${wt_b}" abs
    write_config "${wt_b}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt_a}" claude
    assert_resolved_nothing
}

@test "a main checkout and its subdirectory find the checkout config and ignore an outer parent config" {
    # Fails when the search root is an ancestor of the checkout, a trailing-slash root spelling is not normalized, or a checkout subdirectory does not normalize.
    local outer="${FX_ROOT}/outer"
    local repo="${outer}/repo"
    local main_config="${repo}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    write_config "${outer}/${FX_CONFIG_NAME}" '{}'
    write_config "${main_config}" '{}'

    run_resolver "${repo}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${repo}/" claude
    assert_resolved_to "${main_config}"
    run_resolver "${repo}/sub/dir" claude
    assert_resolved_to "${main_config}"
}

@test "local discovery from a subdirectory of a checkout whose path contains a newline succeeds" {
    # Fails when the resolver splits the git probe output on every newline or rejects a toplevel path containing a newline.
    local repo="${FX_ROOT}/line"$'\n'"break"
    local config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    write_config "${config}" '{}'

    run_resolver "${repo}/sub/dir" claude
    assert_resolved_to "${config}"
}

@test "a checkout whose path ends in a newline does not select a sibling's config" {
    # Fails when a trailing newline is stripped from a git or physical path, mapping the checkout onto a sibling directory.
    local repo="${FX_ROOT}/repo"$'\n'
    local sibling="${FX_ROOT}/repo"
    local sibling_config="${sibling}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    write_config "${sibling_config}" '{}'

    run_resolver "${sibling}" claude
    assert_resolved_to "${sibling_config}"
    run_resolver "${repo}" claude
    assert_resolved_nothing
    run_resolver "${repo}/sub/dir" claude
    assert_resolved_nothing
}

@test "search roots never read an ancestor directory's config" {
    # Fails when discovery walks parent directories above a main checkout or a non-git anchor.
    local parent="${FX_ROOT}/parent"
    local repo="${parent}/repo"
    local non_git="${parent}/non-git/sub/dir"
    local decoy="${parent}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    mkdir -p "${non_git}" || fail "cannot create ${non_git}"
    write_config "${decoy}" '{}'

    run_resolver "${repo}/sub/dir" claude
    assert_resolved_nothing
    run_resolver "${non_git}" claude
    assert_resolved_nothing
}

@test "a non-git anchor finds its own config and ignores its parent's" {
    # Fails when a non-git anchor searches an ancestor instead of using the anchor as its search root.
    local parent="${FX_ROOT}/parent"
    local anchor="${parent}/project"
    local own_config="${anchor}/${FX_CONFIG_NAME}"

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    write_config "${parent}/${FX_CONFIG_NAME}" '{}'
    write_config "${own_config}" '{}'

    run_resolver "${anchor}" claude
    assert_resolved_to "${own_config}"
}

@test "a submodule does not inherit the superproject or its module git directory config" {
    # Fails when a submodule falls back to a config inside its module git directory or the superproject working tree.
    local super_dir="${FX_ROOT}/super"
    local module_git_dir="${super_dir}/.git/modules/submod"
    local decoy="${super_dir}/${FX_CONFIG_NAME}"

    make_submodule "${super_dir}" "submod"
    write_config "${decoy}" '{}'
    write_config "${module_git_dir}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${module_git_dir}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${super_dir}/submod" claude
    assert_resolved_nothing
}

@test "a worktree of a bare repository does not inherit a bare directory config" {
    # Fails when the resolver treats a bare repository directory as a valid main checkout and searches it.
    local bare="${FX_ROOT}/bare"
    local wt="${FX_ROOT}/bare-wt"

    make_bare_with_worktree "${bare}" "${wt}" abs
    write_config "${bare}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_nothing
}

@test "a bare repository at proj/.git does not make the parent directory a fallback main root" {
    # Fails when the parent of a common .git directory is accepted as a main root without checking that it is a non-bare work tree.
    local proj="${FX_ROOT}/proj"
    local wt="${FX_ROOT}/bare-proj-wt"
    local decoy="${proj}/.claude/${FX_CONFIG_NAME}"

    make_bare_with_worktree "${proj}/.git" "${wt}" abs
    write_config "${decoy}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a main checkout with core.worktree set resolves its local config and gives its worktree no fallback" {
    # Fails when the resolver treats the configured work tree as the main root or accepts a main checkout whose top level is not itself.
    local repo="${FX_ROOT}/repo"
    local other="${FX_ROOT}/other"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    mkdir -p "${other}/sub/dir" || fail "cannot create ${other}/sub/dir"
    write_config "${main_config}" '{}'
    write_config "${other}/.claude/${FX_CONFIG_NAME}" '{}'
    git -C "${repo}" config core.worktree "${other}" || fail "cannot set core.worktree"
    add_linked_worktree "${repo}" "${wt}" abs

    run_resolver "${repo}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a worktree of a submodule does not inherit the submodule checkout, superproject or module git directory config" {
    # Fails when fallback accepts a common git directory not named .git or searches the submodule checkout, superproject or module git directory.
    local super_dir="${FX_ROOT}/super"
    local wt="${FX_ROOT}/submod-wt"
    local module_git_dir="${super_dir}/.git/modules/submod"

    make_submodule "${super_dir}" "submod"
    add_linked_worktree "${super_dir}/submod" "${wt}" abs
    write_config "${super_dir}/${FX_CONFIG_NAME}" '{}'
    write_config "${super_dir}/submod/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${module_git_dir}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${module_git_dir}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a linked worktree of an old-form submodule does not inherit the submodule checkout config" {
    # Fails when fallback accepts an embedded submodule .git directory because the superproject check is missing.
    local super_dir="${FX_ROOT}/super"
    local wt="${FX_ROOT}/old-submod-wt"
    local submod_config="${super_dir}/submod/.claude/${FX_CONFIG_NAME}"

    make_old_form_submodule "${super_dir}" "submod"
    add_linked_worktree "${super_dir}/submod" "${wt}" abs
    write_config "${submod_config}" '{}'

    run_resolver "${super_dir}/submod" claude
    assert_resolved_to "${submod_config}"
    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a separate-git-dir checkout finds its own config from a subdirectory" {
    # Fails when the search root is derived from the git directory or a .git directory instead of the checkout root.
    local repo="${FX_ROOT}/sep-repo"
    local own_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_separate_git_dir_repo "${repo}" "${FX_ROOT}/sep-repo.git"
    write_config "${own_config}" '{}'
    write_config "${FX_ROOT}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${repo}/sub/dir" claude
    assert_resolved_to "${own_config}"
}

@test "a separate-git-dir checkout does not fall back to a config inside its git directory" {
    # Fails when the resolver accepts a common git directory not named .git and searches the separate git directory.
    local repo="${FX_ROOT}/sep-repo"
    local git_dir="${FX_ROOT}/sep-repo.git"

    make_separate_git_dir_repo "${repo}" "${git_dir}"
    write_config "${git_dir}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${git_dir}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${repo}" claude
    assert_resolved_nothing
    run_resolver "${repo}/sub/dir" claude
    assert_resolved_nothing
}

@test "a worktree of a separate-git-dir checkout does not inherit the checkout or git directory config" {
    # Fails when fallback accepts a common git directory not named .git or searches the checkout or separate git directory.
    local repo="${FX_ROOT}/sep-repo"
    local git_dir="${FX_ROOT}/sep-repo.git"
    local wt="${FX_ROOT}/sep-wt"

    make_separate_git_dir_repo "${repo}" "${git_dir}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_config "${git_dir}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${git_dir}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a forged git file pointing at a real worktree's gitdir does not trigger fallback" {
    # Fails when a directory is classified as a worktree without its admin directory's gitdir backlink naming its .git file.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local forged="${FX_ROOT}/forged"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    forge_worktree "${forged}" "${wt}"

    run_resolver "${forged}" claude
    assert_resolved_nothing
}

@test "a registered worktree whose .git points at another worktree's admin dir does not inherit main config" {
    # Fails when fallback trusts registry membership and skips the admin directory's gitdir backlink check.
    local repo="${FX_ROOT}/repo"
    local wt_a="${FX_ROOT}/wt-a"
    local wt_b="${FX_ROOT}/wt-b"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local a_config="${wt_a}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt_a}" abs
    add_linked_worktree "${repo}" "${wt_b}" abs
    write_config "${main_config}" '{}'
    write_config "${a_config}" '{}'
    cp "${wt_a}/.git" "${wt_b}/.git" || fail "cannot copy ${wt_a}/.git to ${wt_b}/.git"

    run_resolver "${wt_b}" claude
    assert_resolved_nothing
    run_resolver "${wt_b}/sub/dir" claude
    assert_resolved_nothing
}

@test "a hostile worktree-list path with an embedded newline does not make an unregistered directory inherit main config" {
    # Fails when registry output splitting accepts a forged worktree entry after a path with an embedded newline.
    local repo="${FX_ROOT}/repo"
    local hostile="${FX_ROOT}/hostile"$'\n'"worktree ${FX_ROOT}/forged"
    local forged="${FX_ROOT}/forged"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${hostile}" abs
    write_config "${main_config}" '{}'
    forge_worktree "${forged}" "${hostile}"

    run_resolver "${forged}" claude
    assert_resolved_nothing
    run_resolver "${forged}/sub/dir" claude
    assert_resolved_nothing
}

@test "a custom worktree without git metadata does not inherit a nearby checkout config" {
    # Fails when path heuristics infer a main checkout for a directory that has no git metadata.
    local repo="${FX_ROOT}/repo"
    local custom="${FX_ROOT}/custom-wt"

    make_repo "${repo}"
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    mkdir -p "${custom}/sub/dir" || fail "cannot create ${custom}/sub/dir"

    run_resolver "${custom}" claude
    assert_resolved_nothing
}

@test "a dangling gitdir pointer does not trigger fallback" {
    # Fails when a broken gitdir pointer crashes the resolver or falls back to another checkout.
    local repo="${FX_ROOT}/repo"
    local dangling="${FX_ROOT}/dangling"

    make_repo "${repo}"
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    mkdir -p "${dangling}/sub/dir" || fail "cannot create ${dangling}/sub/dir"
    printf 'gitdir: %s\n' "${FX_ROOT}/missing-gitdir" > "${dangling}/.git" || fail "cannot write dangling .git"

    run_resolver "${dangling}" claude
    assert_resolved_nothing
}

@test "symlinked and trailing-slash worktree spellings still inherit the main config" {
    # Fails when path comparisons compare spellings instead of physical paths and misclassify the worktree.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local link="${FX_ROOT}/wt-link"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    link_path "${wt}" "${link}"

    run_resolver "${wt}/" claude
    assert_resolved_to "${main_config}"
    run_resolver "${link}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${link}/" claude
    assert_resolved_to "${main_config}"
}

@test "symlinked and trailing-slash worktree spellings prefer the worktree's own config" {
    # Fails when a symlinked or trailing-slash anchor misses the worktree config and falls back to main.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local link="${FX_ROOT}/wt-link"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    write_config "${wt_config}" '{}'
    link_path "${wt}" "${link}"

    run_resolver "${wt}/" claude
    assert_resolved_to "${wt_config}"
    run_resolver "${link}" claude
    assert_resolved_to "${wt_config}"
    run_resolver "${link}/" claude
    assert_resolved_to "${wt_config}"
}

@test "a git that fails or is missing makes the resolver search the anchor as-is" {
    # Fails when a nonzero git status aborts resolution, or the anchor is normalized to the worktree root without git.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local anchor="${wt}/sub/dir"
    local anchor_config="${anchor}/${FX_CONFIG_NAME}"
    local git_status

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${wt}/${FX_CONFIG_NAME}" '{}'
    write_config "${anchor_config}" '{}'

    for git_status in 127 128; do
        make_failing_git "${git_status}"
        run_resolver_env "${anchor}" claude "${FX_CONFIG_NAME}" PATH="${FX_GIT_BIN}:${PATH}"
        assert_resolved_to "${anchor_config}"
        run_resolver_env "${wt}/sub" claude "${FX_CONFIG_NAME}" PATH="${FX_GIT_BIN}:${PATH}"
        assert_resolved_nothing
    done
}

@test "exported git repository variables do not redirect resolution to another repository" {
    # Fails when the resolver runs git with an inherited GIT_DIR, GIT_WORK_TREE or GIT_COMMON_DIR instead of unsetting them.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local other="${FX_ROOT}/other"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local assignment anchor

    make_repo "${repo}"
    make_repo "${other}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    write_config "${other}/.claude/${FX_CONFIG_NAME}" '{}'

    for assignment in "GIT_DIR=${other}/.git" "GIT_WORK_TREE=${other}" "GIT_COMMON_DIR=${other}/.git"; do
        for anchor in "${wt}" "${wt}/sub/dir"; do
            run_resolver_env "${anchor}" claude "${FX_CONFIG_NAME}" "${assignment}"
            assert_resolved_to "${main_config}"
        done
    done
}

@test "an existing override config wins over project locations" {
    # Fails when MCP_GH_TOOLING_CONFIG is ignored or discovery runs despite the override.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local override="${FX_ROOT}/override/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_config "${wt}/${FX_CONFIG_NAME}" '{}'
    write_config "${override}" '{}'
    export MCP_GH_TOOLING_CONFIG="${override}"

    run_resolver "${wt}" claude
    assert_resolved_to "${override}"
}

@test "a relative override resolves against the anchor, not the process cwd or worktree root" {
    # Fails when a relative override resolves against the resolver's process cwd or the worktree root.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local anchor="${wt}/sub/dir"
    local override="${anchor}/relative.json"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${override}" '{}'
    write_config "${wt}/relative.json" '{}'
    write_config "${FX_CWD}/relative.json" '{}'
    export MCP_GH_TOOLING_CONFIG="relative.json"

    run_resolver "${anchor}" claude
    assert_resolved_to "${override}"
}

@test "a missing override file reports the override error without discovery" {
    # Fails when a missing MCP_GH_TOOLING_CONFIG triggers project config discovery.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local decoy="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_config "${decoy}" '{}'
    export MCP_GH_TOOLING_CONFIG="${FX_ROOT}/missing-override.json"

    run_resolver "${wt}" claude
    assert_resolved_missing_override
}

@test "an empty override is treated as unset and allows discovery" {
    # Fails when an explicitly empty MCP_GH_TOOLING_CONFIG suppresses discovery.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_config "${wt_config}" '{}'
    export MCP_GH_TOOLING_CONFIG=""

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
}

@test "a worktree config found locally performs no worktree registry lookup" {
    # Fails when worktree-root resolution skips git or still runs git worktree list when a local config exists.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'
    write_config "${wt_config}" '{}'
    install_git_logger

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "expected 0 worktree list lookups, got $(registry_lookups)"
}

@test "a worktree with no local config performs no worktree registry lookup" {
    # Fails when main fallback consults git worktree list instead of verifying the git metadata.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    install_git_logger

    run_resolver "${wt}" claude
    assert_resolved_to "${main_config}"
    assert_git_ran
    [[ "$(registry_lookups)" -eq 0 ]] || fail "expected 0 worktree list lookups, got $(registry_lookups)"
}

@test "resolution leaves repository config, worktree admin files and gitdir pointers untouched" {
    # Fails when resolution rewrites a worktree link or writes relative-worktree git configuration.
    local repo="${FX_ROOT}/repo"
    local wt_abs="${FX_ROOT}/wt-abs"
    local wt_rel="${FX_ROOT}/wt-rel"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local before after

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt_abs}" abs
    add_linked_worktree "${repo}" "${wt_rel}" rel
    write_config "${main_config}" '{}'

    before=$(metadata_digest "${repo}" "${wt_abs}" "${wt_rel}") || fail "cannot digest metadata before resolution"
    run_resolver "${wt_abs}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${wt_rel}" claude
    assert_resolved_to "${main_config}"
    after=$(metadata_digest "${repo}" "${wt_abs}" "${wt_rel}") || fail "cannot digest metadata after resolution"
    [[ "${before}" == "${after}" ]] || fail "worktree metadata changed during resolution"
}
