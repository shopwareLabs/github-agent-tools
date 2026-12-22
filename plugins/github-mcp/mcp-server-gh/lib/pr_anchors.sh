#!/usr/bin/env bash
# Anchor validation helpers for gh-tooling MCP servers

#######################################
# Fetch the PR head SHA and every files page needed to validate anchors.
# Pages are fetched 100 files at a time, up to 30 pages (3000 files). The
# result stays complete only when the final page is short, so a path absent at
# the API cap stays unknown instead of reading as invalid.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the JSON result or problem,
#   $2 repository in owner/repo format,
#   $3 pull request number.
# Outputs:
#   Nothing on stdout; sets $1 to {"head_sha":...,"files_pages":[...]} on
#   success or a problem description on failure.
# Returns:
#   0 on success; otherwise 1, or gh's exit status when a fetch failed.
#######################################
_gh_pr_anchor_fetch() {
    local __gh_paf_var="$1" __gh_paf_repo="$2" __gh_paf_number="$3"
    local __gh_paf_head __gh_paf_err __gh_paf_exit=0

    _gh_command_output __gh_paf_head __gh_paf_err \
        gh api "repos/${__gh_paf_repo}/pulls/${__gh_paf_number}" --jq '.head.sha' || __gh_paf_exit=$?
    if [[ ${__gh_paf_exit} -ne 0 ]]; then
        printf -v "${__gh_paf_var}" '%s' "failed to fetch pull request ${__gh_paf_number}: ${__gh_paf_head}"
        return "${__gh_paf_exit}"
    fi
    if [[ -z "${__gh_paf_head}" || ! "${__gh_paf_head}" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
        printf -v "${__gh_paf_var}" '%s' "pull request ${__gh_paf_number} response has no valid head SHA"
        return 1
    fi

    local __gh_paf_pages="[]" __gh_paf_page=1 __gh_paf_total=0
    while [[ ${__gh_paf_page} -le 30 ]]; do
        local __gh_paf_page_out __gh_paf_page_err __gh_paf_page_exit=0
        _gh_command_output __gh_paf_page_out __gh_paf_page_err \
            gh api "repos/${__gh_paf_repo}/pulls/${__gh_paf_number}/files?per_page=100&page=${__gh_paf_page}" || __gh_paf_page_exit=$?
        if [[ ${__gh_paf_page_exit} -ne 0 ]]; then
            printf -v "${__gh_paf_var}" '%s' "failed to fetch files page ${__gh_paf_page} for pull request ${__gh_paf_number}: ${__gh_paf_page_out}"
            return "${__gh_paf_page_exit}"
        fi
        if ! jq -e 'type == "array" and all(.[]; type == "object" and (.filename | type == "string") and (.filename | length > 0))' \
            >/dev/null 2>&1 <<< "${__gh_paf_page_out}"; then
            printf -v "${__gh_paf_var}" '%s' "malformed files page ${__gh_paf_page} for pull request ${__gh_paf_number}"
            return 1
        fi
        if ! __gh_paf_pages=$(jq -c --argjson page "${__gh_paf_page_out}" '. + [$page]' <<< "${__gh_paf_pages}" 2>/dev/null); then
            printf -v "${__gh_paf_var}" '%s' "malformed files page ${__gh_paf_page} for pull request ${__gh_paf_number}"
            return 1
        fi
        local __gh_paf_count
        __gh_paf_count=$(jq 'length' <<< "${__gh_paf_page_out}")
        __gh_paf_total=$((__gh_paf_total + __gh_paf_count))
        if [[ ${__gh_paf_count} -lt 100 ]]; then
            break
        fi
        if [[ ${__gh_paf_page} -ge 30 || ${__gh_paf_total} -ge 3000 ]]; then
            break
        fi
        __gh_paf_page=$((__gh_paf_page + 1))
    done

    local __gh_paf_result
    if ! __gh_paf_result=$(jq -nc --arg head_sha "${__gh_paf_head}" --argjson files_pages "${__gh_paf_pages}" \
        '{head_sha: $head_sha, files_pages: $files_pages}' 2>/dev/null); then
        printf -v "${__gh_paf_var}" '%s' "could not build anchor validation input for pull request ${__gh_paf_number}"
        return 1
    fi
    printf -v "${__gh_paf_var}" '%s' "${__gh_paf_result}"
}

#######################################
# Parse one file patch into the line numbers present on each diff side.
# '+' lines are RIGHT/new, '-' lines are LEFT/old, and context lines belong to
# both sides. CRLF endings are tolerated and a "\ No newline at end of file"
# marker consumes no line. Every hunk header must parse and its declared line
# counts must match its body, otherwise the patch is unparsable.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives LEFT line numbers,
#   $2 name of the caller's variable that receives RIGHT line numbers,
#   $3 patch text.
# Outputs:
#   Nothing on stdout; sets $1 and $2 to space-padded line-number sets.
# Returns:
#   0 when the patch parsed completely, 1 otherwise.
#######################################
_gh_pr_anchor_parse_patch() {
    local __gh_papp_left_var="$1" __gh_papp_right_var="$2" __gh_papp_patch="$3"
    local __gh_papp_left=" " __gh_papp_right=" "
    local __gh_papp_line="" __gh_papp_header_seen=0 __gh_papp_in_hunk=0
    local __gh_papp_old_remaining=0 __gh_papp_new_remaining=0
    local __gh_papp_old_line=0 __gh_papp_new_line=0

    while IFS= read -r __gh_papp_line || [[ -n "${__gh_papp_line}" ]]; do
        __gh_papp_line="${__gh_papp_line%$'\r'}"
        if [[ "${__gh_papp_line}" == @@* ]]; then
            if [[ ${__gh_papp_in_hunk} -eq 1 && (${__gh_papp_old_remaining} -ne 0 || ${__gh_papp_new_remaining} -ne 0) ]]; then
                return 1
            fi
            if [[ "${__gh_papp_line}" =~ ^@@\ -([0-9]+)(,([0-9]+))?\ \+([0-9]+)(,([0-9]+))?\ @@ ]]; then
                local __gh_papp_old_start="${BASH_REMATCH[1]}"
                local __gh_papp_old_count="${BASH_REMATCH[3]:-1}"
                local __gh_papp_new_start="${BASH_REMATCH[4]}"
                local __gh_papp_new_count="${BASH_REMATCH[6]:-1}"
                __gh_papp_old_line="${__gh_papp_old_start}"
                __gh_papp_new_line="${__gh_papp_new_start}"
                __gh_papp_old_remaining="${__gh_papp_old_count}"
                __gh_papp_new_remaining="${__gh_papp_new_count}"
                __gh_papp_in_hunk=1
                __gh_papp_header_seen=1
                continue
            fi
            return 1
        fi
        if [[ ${__gh_papp_header_seen} -eq 0 ]]; then
            if [[ -z "${__gh_papp_line}" ]]; then
                continue
            fi
            return 1
        fi
        if [[ "${__gh_papp_line:0:1}" == "\\" ]]; then
            continue
        fi
        case "${__gh_papp_line:0:1}" in
            " ")
                if [[ ${__gh_papp_old_remaining} -le 0 || ${__gh_papp_new_remaining} -le 0 ]]; then
                    return 1
                fi
                __gh_papp_left+=" ${__gh_papp_old_line}"
                __gh_papp_right+=" ${__gh_papp_new_line}"
                __gh_papp_old_line=$((__gh_papp_old_line + 1))
                __gh_papp_new_line=$((__gh_papp_new_line + 1))
                __gh_papp_old_remaining=$((__gh_papp_old_remaining - 1))
                __gh_papp_new_remaining=$((__gh_papp_new_remaining - 1))
                ;;
            "-")
                if [[ ${__gh_papp_old_remaining} -le 0 ]]; then
                    return 1
                fi
                __gh_papp_left+=" ${__gh_papp_old_line}"
                __gh_papp_old_line=$((__gh_papp_old_line + 1))
                __gh_papp_old_remaining=$((__gh_papp_old_remaining - 1))
                ;;
            "+")
                if [[ ${__gh_papp_new_remaining} -le 0 ]]; then
                    return 1
                fi
                __gh_papp_right+=" ${__gh_papp_new_line}"
                __gh_papp_new_line=$((__gh_papp_new_line + 1))
                __gh_papp_new_remaining=$((__gh_papp_new_remaining - 1))
                ;;
            *)
                return 1
                ;;
        esac
    done <<< "${__gh_papp_patch}"

    if [[ ${__gh_papp_header_seen} -ne 1 || ${__gh_papp_in_hunk} -ne 1 ]]; then
        return 1
    fi
    if [[ ${__gh_papp_old_remaining} -ne 0 || ${__gh_papp_new_remaining} -ne 0 ]]; then
        return 1
    fi
    printf -v "${__gh_papp_left_var}" '%s' "${__gh_papp_left}"
    printf -v "${__gh_papp_right_var}" '%s' "${__gh_papp_right}"
}

#######################################
# Validate comment anchors against the PR head SHA and its file pages.
# A complete file list makes an absent path invalid; an incomplete list makes
# it unknown. Missing patches and unparsable hunks stay unknown. The report
# keeps one result per input comment in input order.
# Globals:
#   none
# Arguments:
#   $1 name of the caller's variable that receives the report,
#   $2 PR head SHA,
#   $3 files pages as a JSON array of page arrays,
#   $4 comments as a JSON array.
# Outputs:
#   Nothing on stdout; sets $1 to the validation report on success or a
#   problem description on failure.
# Returns:
#   0 when a report was produced, 1 when the input was malformed.
#######################################
_gh_pr_anchor_validate() {
    local __gh_pav_var="$1" __gh_pav_head="$2" __gh_pav_pages="$3" __gh_pav_comments="$4"

    if [[ -z "${__gh_pav_head}" ]]; then
        printf -v "${__gh_pav_var}" '%s' "missing head SHA"
        return 1
    fi
    if ! jq -e 'type == "array" and all(.[]; type == "array")' >/dev/null 2>&1 <<< "${__gh_pav_pages}"; then
        printf -v "${__gh_pav_var}" '%s' "files pages must be a JSON array of page arrays"
        return 1
    fi
    if ! jq -e '
        type == "array" and all(.[];
            type == "object"
            and (.path | type == "string" and length > 0)
            and (.line | type == "number" and . == floor)
            and ((.side // "RIGHT") == "LEFT" or (.side // "RIGHT") == "RIGHT")
            and (if ((.start_line // null) == null and (.start_side // null) == null) then true
                 else ((.start_line | type == "number" and . == floor) and (.start_side == "LEFT" or .start_side == "RIGHT")) end)
            and (if .commit_id == null then true else (.commit_id | type == "string" and length > 0) end)
        )' >/dev/null 2>&1 <<< "${__gh_pav_comments}"; then
        printf -v "${__gh_pav_var}" '%s' "comments must be an array of objects with path, line, optional side, paired start_line/start_side, and optional commit_id"
        return 1
    fi

    local __gh_pav_page_count __gh_pav_last_count __gh_pav_complete=false
    __gh_pav_page_count=$(jq 'length' <<< "${__gh_pav_pages}") || {
        printf -v "${__gh_pav_var}" '%s' "could not read files pages"
        return 1
    }
    __gh_pav_last_count=$(jq 'if length == 0 then 0 else (.[-1] | length) end' <<< "${__gh_pav_pages}") || {
        printf -v "${__gh_pav_var}" '%s' "could not read files pages"
        return 1
    }
    if [[ ${__gh_pav_page_count} -gt 0 && ${__gh_pav_last_count} -lt 100 ]]; then
        __gh_pav_complete=true
    fi

    local __gh_pav_count __gh_pav_results="" __gh_pav_sep=""
    __gh_pav_count=$(jq 'length' <<< "${__gh_pav_comments}") || {
        printf -v "${__gh_pav_var}" '%s' "could not read comments"
        return 1
    }
    local __gh_pav_i=0
    while [[ ${__gh_pav_i} -lt ${__gh_pav_count} ]]; do
        local __gh_pav_comment
        __gh_pav_comment=$(jq -c ".[${__gh_pav_i}]" <<< "${__gh_pav_comments}") || {
            printf -v "${__gh_pav_var}" '%s' "could not read comment ${__gh_pav_i}"
            return 1
        }
        local __gh_pav_path __gh_pav_line __gh_pav_side __gh_pav_start_line
        local __gh_pav_start_side __gh_pav_commit
        local __gh_pav_line_json __gh_pav_start_line_json __gh_pav_start_side_json
        __gh_pav_path=$(jq -r '.path' <<< "${__gh_pav_comment}")
        __gh_pav_line=$(jq -r '.line | tostring' <<< "${__gh_pav_comment}")
        __gh_pav_side=$(jq -r '.side // "RIGHT"' <<< "${__gh_pav_comment}")
        __gh_pav_start_line=$(jq -r 'if .start_line == null then "" else (.start_line | tostring) end' <<< "${__gh_pav_comment}")
        __gh_pav_start_side=$(jq -r '.start_side // ""' <<< "${__gh_pav_comment}")
        __gh_pav_commit=$(jq -r '.commit_id // ""' <<< "${__gh_pav_comment}")
        __gh_pav_line_json=$(jq -c '.line' <<< "${__gh_pav_comment}")
        __gh_pav_start_line_json=$(jq -c 'if .start_line == null then null else .start_line end' <<< "${__gh_pav_comment}")
        __gh_pav_start_side_json=$(jq -c '.start_side // null' <<< "${__gh_pav_comment}")

        local __gh_pav_status="" __gh_pav_reason=""
        if [[ -n "${__gh_pav_commit}" && "${__gh_pav_commit}" != "${__gh_pav_head}" ]]; then
            __gh_pav_status=unknown
            __gh_pav_reason="commit_id does not match the PR head"
        fi
        if [[ -z "${__gh_pav_status}" ]]; then
            local __gh_pav_file
            if ! __gh_pav_file=$(jq -c --arg path "${__gh_pav_path}" \
                '[.[][] | select(.filename == $path)][0] // null' <<< "${__gh_pav_pages}"); then
                printf -v "${__gh_pav_var}" '%s' "could not read files pages"
                return 1
            fi
            if [[ "${__gh_pav_file}" == "null" ]]; then
                if [[ "${__gh_pav_complete}" == "true" ]]; then
                    __gh_pav_status=invalid
                    __gh_pav_reason="path not in the PR file list"
                else
                    __gh_pav_status=unknown
                    __gh_pav_reason="path not in the fetched file list"
                fi
            else
                local __gh_pav_patch_type __gh_pav_patch
                __gh_pav_patch_type=$(jq -r '.patch | type' <<< "${__gh_pav_file}")
                if [[ "${__gh_pav_patch_type}" == "string" ]]; then
                    __gh_pav_patch=$(jq -r '.patch' <<< "${__gh_pav_file}")
                else
                    __gh_pav_patch=""
                fi
                if [[ -z "${__gh_pav_patch}" ]]; then
                    __gh_pav_status=unknown
                    __gh_pav_reason="missing patch"
                else
                    local __gh_pav_left __gh_pav_right
                    if ! _gh_pr_anchor_parse_patch __gh_pav_left __gh_pav_right "${__gh_pav_patch}"; then
                        __gh_pav_status=unknown
                        __gh_pav_reason="unparsable patch"
                    else
                        local __gh_pav_line_set
                        if [[ "${__gh_pav_side}" == "LEFT" ]]; then
                            __gh_pav_line_set=" ${__gh_pav_left} "
                        else
                            __gh_pav_line_set=" ${__gh_pav_right} "
                        fi
                        if [[ "${__gh_pav_line_set}" != *" ${__gh_pav_line} "* ]]; then
                            __gh_pav_status=invalid
                            __gh_pav_reason="line not on the declared side"
                        elif [[ -n "${__gh_pav_start_line}" ]]; then
                            if [[ "${__gh_pav_start_line}" -gt "${__gh_pav_line}" ]]; then
                                __gh_pav_status=invalid
                                __gh_pav_reason="start_line is greater than line"
                            else
                                local __gh_pav_start_set
                                if [[ "${__gh_pav_start_side}" == "LEFT" ]]; then
                                    __gh_pav_start_set=" ${__gh_pav_left} "
                                else
                                    __gh_pav_start_set=" ${__gh_pav_right} "
                                fi
                                if [[ "${__gh_pav_start_set}" != *" ${__gh_pav_start_line} "* ]]; then
                                    __gh_pav_status=invalid
                                    __gh_pav_reason="start_line not on its declared side"
                                else
                                    __gh_pav_status=valid
                                fi
                            fi
                        else
                            __gh_pav_status=valid
                        fi
                    fi
                fi
            fi
        fi

        local __gh_pav_result
        if ! __gh_pav_result=$(jq -nc \
            --argjson index "${__gh_pav_i}" \
            --arg path "${__gh_pav_path}" \
            --argjson line "${__gh_pav_line_json}" \
            --arg side "${__gh_pav_side}" \
            --argjson start_line "${__gh_pav_start_line_json}" \
            --argjson start_side "${__gh_pav_start_side_json}" \
            --arg status "${__gh_pav_status}" \
            --arg reason "${__gh_pav_reason}" \
            '{index: $index, path: $path, line: $line, side: $side,
              start_line: $start_line, start_side: $start_side,
              status: $status, reason: (if $reason == "" then null else $reason end)}' 2>/dev/null); then
            printf -v "${__gh_pav_var}" '%s' "could not build result for comment ${__gh_pav_i}"
            return 1
        fi
        __gh_pav_results+="${__gh_pav_sep}${__gh_pav_result}"
        __gh_pav_sep=","
        __gh_pav_i=$((__gh_pav_i + 1))
    done

    local __gh_pav_report
    if ! __gh_pav_report=$(jq -nc \
        --arg head_sha "${__gh_pav_head}" \
        --argjson files_complete "${__gh_pav_complete}" \
        --argjson results "[${__gh_pav_results}]" \
        '{head_sha: $head_sha, files_complete: $files_complete, results: $results}' 2>/dev/null); then
        printf -v "${__gh_pav_var}" '%s' "could not build validation report"
        return 1
    fi
    printf -v "${__gh_pav_var}" '%s' "${__gh_pav_report}"
}
