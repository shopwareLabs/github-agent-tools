#!/usr/bin/env bats
# bats file_tags=github-mcp,linked-worktree,resolver
bats_require_minimum_version 1.11.0

load 'test_helper/common_setup'
load 'test_helper/config_fixtures'

setup() {
    isolate_git
}

@test "linked worktrees with absolute and relative gitdir pointers inherit the main config, including a main path with a space" {
    # Fails when main-checkout fallback stops at the first whitespace in the porcelain worktree line, or rejects a relative gitdir pointer.
    local repo="${FX_ROOT}/main repo"
    local wt_abs="${FX_ROOT}/wt abs"
    local wt_rel="${FX_ROOT}/wt rel"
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

@test "a worktree subdirectory anchor finds the worktree root config and ignores a subdirectory config" {
    # Fails when the anchor is searched as given instead of as git's toplevel, or a subdirectory config outranks the worktree root config.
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

@test "a worktree subdirectory anchor inherits the main config only when the worktree has none" {
    # Fails when a worktree subdirectory anchor misses main fallback or selects a subdirectory decoy config.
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

@test "a lower-priority local worktree config beats a higher-priority main config" {
    # Fails when main-checkout locations are searched before the worktree's own lower-priority editor location.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/.aiassistant/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${main_config}" '{}'
    write_config "${wt_config}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_to "${wt_config}"
}

@test "a main checkout and its subdirectory search only the checkout root" {
    # Fails when a main checkout searches an ancestor, adjacent, or sibling worktree config, or a subdirectory anchor does not resolve to the checkout root.
    local parent="${FX_ROOT}/parent"
    local repo="${parent}/repo"
    local sibling="${parent}/repo-wt"
    local adjacent="${parent}/adjacent"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${sibling}" abs
    write_config "${parent}/${FX_CONFIG_NAME}" '{}'
    write_config "${sibling}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${adjacent}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${main_config}" '{}'

    run_resolver "${repo}" claude
    assert_resolved_to "${main_config}"
    run_resolver "${repo}/sub/dir" claude
    assert_resolved_to "${main_config}"

    rm -f "${main_config}" || fail "cannot remove main config"
    run_resolver "${repo}" claude
    assert_resolved_nothing
    run_resolver "${repo}/sub/dir" claude
    assert_resolved_nothing
}

@test "a bare repository at proj/.git does not give its worktree inheritance from proj" {
    # Fails when the resolver accepts a bare first porcelain record because proj/.git exists.
    local proj="${FX_ROOT}/proj"
    local wt="${FX_ROOT}/bare-proj-wt"

    make_bare_with_worktree "${proj}/.git" "${wt}" abs
    write_config "${proj}/.claude/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_nothing
    run_resolver "${wt}/sub/dir" claude
    assert_resolved_nothing
}

@test "a bare first record stops the resolver from scanning later worktree records" {
    # Fails when the resolver skips an unsuitable first record and uses a later sibling worktree as the main root.
    local proj="${FX_ROOT}/proj"
    local wt_sibling="${FX_ROOT}/bare-wt-a"
    local wt_target="${FX_ROOT}/bare-wt-z"

    make_bare_with_worktree "${proj}/.git" "${wt_sibling}" abs
    add_linked_worktree "${proj}/.git" "${wt_target}" abs
    write_config "${wt_sibling}/.claude/${FX_CONFIG_NAME}" '{}'

    run_resolver "${wt_target}" claude
    assert_resolved_nothing
    run_resolver "${wt_target}/sub/dir" claude
    assert_resolved_nothing
}

@test "a non-git anchor searches only itself" {
    # Fails when a non-git anchor walks up to an ancestor config, or ignores its own config.
    local parent="${FX_ROOT}/parent"
    local anchor="${parent}/project"
    local own_config="${anchor}/${FX_CONFIG_NAME}"

    mkdir -p "${anchor}" || fail "cannot create ${anchor}"
    write_config "${parent}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${anchor}" claude
    assert_resolved_nothing

    write_config "${own_config}" '{}'
    run_resolver "${anchor}" claude
    assert_resolved_to "${own_config}"
}

@test "host directory order starts with the active host" {
    # Fails when the active host directory is not searched first.
    local host repo wt
    for host in claude pi codex; do
        repo="${FX_ROOT}/active-host-${host}"
        wt="${FX_ROOT}/active-host-${host}-wt"
        make_repo "${repo}"
        add_linked_worktree "${repo}" "${wt}" abs
        write_config "${repo}/.claude/${FX_CONFIG_NAME}" '{}'
        write_config "${repo}/.codex/${FX_CONFIG_NAME}" '{}'
        write_config "${repo}/.pi/${FX_CONFIG_NAME}" '{}'

        run_resolver "${wt}" "${host}"
        assert_resolved_to "${repo}/.${host}/${FX_CONFIG_NAME}"
    done
}

@test "remaining host directories follow the fixed order when the active host has no config" {
    # Fails when the host directory order after the active host deviates from claude, codex, pi.
    local host repo wt dir expected
    for host in claude pi codex; do
        repo="${FX_ROOT}/remaining-host-${host}"
        wt="${FX_ROOT}/remaining-host-${host}-wt"
        make_repo "${repo}"
        add_linked_worktree "${repo}" "${wt}" abs
        expected=""
        for dir in .claude .codex .pi; do
            if [[ "${dir}" == ".${host}" ]]; then
                continue
            fi
            write_config "${repo}/${dir}/${FX_CONFIG_NAME}" '{}'
            if [[ -z "${expected}" ]]; then
                expected="${repo}/${dir}/${FX_CONFIG_NAME}"
            fi
        done

        run_resolver "${wt}" "${host}"
        assert_resolved_to "${expected}"
    done
}

@test "host directories outrank editor directories, which outrank the project root" {
    # Fails when the project root or an editor directory is searched before a host directory, or the project root before an editor directory.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local host_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local editor_config="${repo}/.zed/${FX_CONFIG_NAME}"
    local root_config="${repo}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    write_config "${host_config}" '{}'
    write_config "${editor_config}" '{}'
    write_config "${root_config}" '{}'

    run_resolver "${wt}" claude
    assert_resolved_to "${host_config}"

    rm -f "${host_config}" || fail "cannot remove host config"
    run_resolver "${wt}" claude
    assert_resolved_to "${editor_config}"

    rm -f "${editor_config}" || fail "cannot remove editor config"
    run_resolver "${wt}" claude
    assert_resolved_to "${root_config}"
}

@test "editor directories and the project root keep the documented priority order" {
    # Fails when an editor directory is dropped or searched out of order against another editor or the root file.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local editor
    local -a editors=(.zed .windsurf .kiro .cursor .cline .amazonq .aiassistant)

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    for editor in "${editors[@]}"; do
        write_config "${repo}/${editor}/${FX_CONFIG_NAME}" '{}'
    done
    write_config "${repo}/${FX_CONFIG_NAME}" '{}'

    for editor in "${editors[@]}"; do
        run_resolver "${wt}" claude
        assert_resolved_to "${repo}/${editor}/${FX_CONFIG_NAME}"
        rm -f "${repo}/${editor}/${FX_CONFIG_NAME}" || fail "cannot remove ${editor} config"
    done

    run_resolver "${wt}" claude
    assert_resolved_to "${repo}/${FX_CONFIG_NAME}"
}

@test "symlinked and trailing-slash subdirectory anchors resolve to the worktree root" {
    # Fails when a symlinked or trailing-slash subdirectory anchor is searched as given instead of resolved to the worktree root.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local link="${FX_ROOT}/wt-link"
    local main_config="${repo}/.claude/${FX_CONFIG_NAME}"
    local wt_config="${wt}/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    add_linked_worktree "${repo}" "${wt}" abs
    link_path "${wt}" "${link}"
    write_config "${main_config}" '{}'

    run_resolver "${link}/sub/dir" claude
    assert_resolved_to "${main_config}"
    run_resolver "${wt}/sub/dir/" claude
    assert_resolved_to "${main_config}"

    write_config "${wt_config}" '{}'
    run_resolver "${link}/sub/dir" claude
    assert_resolved_to "${wt_config}"
    run_resolver "${wt}/sub/dir/" claude
    assert_resolved_to "${wt_config}"
}

@test "a differently cased anchor subdirectory resolves to the checkout root" {
    # Fails when the resolver treats the anchor spelling literally instead of resolving it through git to the checkout root.
    local repo="${FX_ROOT}/case-repo"
    local config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_repo "${repo}"
    mkdir -p "${repo}/SubDir" || fail "cannot create SubDir"
    if [[ ! -d "${repo}/subdir" ]]; then
        skip "filesystem is case-sensitive"
    fi
    write_config "${config}" '{}'

    run_resolver "${repo}/subdir" claude
    assert_resolved_to "${config}"
}

@test "a working tree of a modern submodule, a separate-git-dir checkout, or a bare repository gets no inheritance while a standard worktree does" {
    # Fails when fallback accepts a first record without a .git entry, or reads a decoy from a sibling worktree, workspace parent, host directory, or git directory.
    local base="${FX_ROOT}/nonstd"
    local std_repo="${base}/std/repo"
    local std_wt="${base}/std/wt"
    local std_config="${std_repo}/.claude/${FX_CONFIG_NAME}"
    local super_dir="${base}/sub/super"
    local sub_sibling="${base}/sub/sibling-wt"
    local sub_wt="${base}/sub/wt"
    local sep_ws="${base}/sep/ws"
    local sep_repo="${sep_ws}/repo"
    local sep_wt="${sep_ws}/wt"
    local bare="${base}/bare/repo.git"
    local bare_wt="${base}/bare/wt"

    make_repo "${std_repo}"
    add_linked_worktree "${std_repo}" "${std_wt}" abs
    write_config "${std_config}" '{}'
    run_resolver "${std_wt}" claude
    assert_resolved_to "${std_config}"

    make_submodule "${super_dir}" "submod"
    add_linked_worktree "${super_dir}/submod" "${sub_sibling}" abs
    add_linked_worktree "${super_dir}/submod" "${sub_wt}" abs
    write_config "${super_dir}/${FX_CONFIG_NAME}" '{}'
    write_config "${super_dir}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${sub_sibling}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${super_dir}/.git/modules/submod/${FX_CONFIG_NAME}" '{}'
    run_resolver "${sub_wt}" claude
    assert_resolved_nothing
    run_resolver "${sub_wt}/sub/dir" claude
    assert_resolved_nothing

    make_separate_git_dir_repo "${sep_repo}" "${sep_ws}/repo.git"
    add_linked_worktree "${sep_repo}" "${sep_wt}" abs
    write_config "${sep_ws}/.claude/${FX_CONFIG_NAME}" '{}'
    write_config "${base}/sep/${FX_CONFIG_NAME}" '{}'
    write_config "${sep_ws}/repo.git/${FX_CONFIG_NAME}" '{}'
    run_resolver "${sep_wt}" claude
    assert_resolved_nothing

    make_bare_with_worktree "${bare}" "${bare_wt}" abs
    write_config "${base}/bare/.claude/${FX_CONFIG_NAME}" '{}'
    run_resolver "${bare_wt}" claude
    assert_resolved_nothing
}

@test "a separate-git-dir checkout finds its own config from a subdirectory" {
    # Fails when the search root is derived from the git directory instead of the checkout root.
    local ws="${FX_ROOT}/sep-checkout"
    local repo="${ws}/repo"
    local own_config="${repo}/.claude/${FX_CONFIG_NAME}"

    make_separate_git_dir_repo "${repo}" "${ws}/repo.git"
    write_config "${own_config}" '{}'
    write_config "${ws}/${FX_CONFIG_NAME}" '{}'

    run_resolver "${repo}/sub/dir" claude
    assert_resolved_to "${own_config}"
}

@test "a failing or missing git searches the anchor as-is and never runs worktree list" {
    # Fails when a nonzero git status aborts resolution, or the resolver calls worktree list after rev-parse failed.
    local repo="${FX_ROOT}/repo"
    local wt="${FX_ROOT}/wt"
    local anchor="${wt}/sub/dir"
    local anchor_config="${anchor}/${FX_CONFIG_NAME}"
    local git_status
    local repo2="${FX_ROOT}/repo-nofallback"
    local wt2="${FX_ROOT}/wt-nofallback"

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

    make_repo "${repo2}"
    add_linked_worktree "${repo2}" "${wt2}" abs
    write_config "${repo2}/.claude/${FX_CONFIG_NAME}" '{}'
    make_rev_parse_failing_git
    run_resolver_env "${wt2}" claude "${FX_CONFIG_NAME}" \
        PATH="${FX_GIT_BIN}:${PATH}" FX_FAKE_WORKTREE_PATH="${repo2}"
    assert_resolved_nothing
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
    # Fails when MCP_GH_TOOLING_CONFIG is ignored.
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
