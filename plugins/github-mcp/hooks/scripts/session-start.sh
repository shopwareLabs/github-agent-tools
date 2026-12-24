#!/usr/bin/env bash
# SessionStart hook: inject gh-tooling MCP tool usage directives into conversation context.
# Reads template from hooks/prompts/mcp-tool-directives.md, assembles dynamic sections
# from .mcp-gh-tooling.json config, appends the active host's hooks/prompts/host-<host>.md
# when one exists, and outputs to stdout as JSON additionalContext.
set -euo pipefail

HOOK_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT_DIR="${HOOK_DIR}/scripts"
PROMPTS_DIR="${HOOK_DIR}/prompts"
PROMPT_FILE="${PROMPTS_DIR}/mcp-tool-directives.md"
source "${SCRIPT_DIR}/lib/common.sh"

INPUT=$(cat)
resolve_hook_context "${INPUT}"
# shellcheck disable=SC2310  # load_mcp_config returns its status explicitly
load_mcp_config "gh-tooling" || exit 1
config_file="${CONFIG_FILE}"

[[ ! -f "${PROMPT_FILE}" ]] && exit 0

# Read template
template=$(<"${PROMPT_FILE}")

# Build write section
write_section=""
write_enabled="false"
if [[ -n "${config_file}" ]]; then
    write_enabled=$(github_mcp_config_value "${config_file}" 'if .enable_write_server == true then "true" else "false" end' "false") || exit 1
fi

if [[ "${write_enabled}" == "true" ]]; then
    write_section=$(<"${PROMPTS_DIR}/write-operations-enabled.md")
else
    write_section=$(<"${PROMPTS_DIR}/write-operations-disabled.md")
fi

# Build label section
label_section=""
if [[ -n "${config_file}" ]]; then
    local_has_labels=$(github_mcp_config_value "${config_file}" 'if has("labels") and (.labels | length > 0) then "true" else "false" end' "false") || exit 1
    if [[ "${local_has_labels}" == "true" ]]; then
        label_lines=$(github_mcp_config_value "${config_file}" '.labels | to_entries[] | [.key, .value] | @tsv' "") || exit 1
        label_section=$(<"${PROMPTS_DIR}/label-definitions-header.md")
        while IFS=$'\t' read -r name desc; do
            label_section+=$'\n'"- ${name}: ${desc}"
        done <<<"${label_lines}"
    fi
fi

# Assemble: replace placeholders
assembled="${template/\{\{WRITE_SECTION\}\}/${write_section}}"
assembled="${assembled/\{\{LABEL_SECTION\}\}/${label_section}}"

# Append the active host's note, if it has one, after one blank line
host_note="${PROMPTS_DIR}/host-${HOOK_HOST}.md"
if [[ -f "${host_note}" ]]; then
    assembled="${assembled%$'\n'}"$'\n\n'"$(<"${host_note}")"
fi

# Output as JSON additionalContext
context=$(printf '%s' "${assembled}" | jq -Rs '.')
cat <<EOF
{
  "hookSpecificOutput": {
    "hookEventName": "SessionStart",
    "additionalContext": ${context}
  }
}
EOF

exit 0
