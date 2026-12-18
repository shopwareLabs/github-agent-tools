#!/bin/bash
# Stand-in for the gh CLI in pi_e2e.bats, linked as `gh` first on PATH so no
# call reaches GitHub. Logs every invocation to $GH_LOG as one line, and its
# argv NUL-separated to a file of its own named $GH_LOG.argv.<random>. Answers
# `pr view <n> --repo <r> --json <fields>` with {"number":<n>,"title":"stub"}
# restricted to the requested fields, fails it for PR 404 as gh does for a
# missing PR, and answers `pr comment <n> --body <text> --repo <r>` with a
# success line; anything else fails.

set -euo pipefail

printf '%s\n' "$*" >> "${GH_LOG:?GH_LOG must point at the invocation log}"
# A file per call, because one codemode script runs several gh processes at once.
printf '%s\0' "$@" > "$(mktemp "${GH_LOG}.argv.XXXXXX")"

if [[ $# -eq 7 && "$1" == "pr" && "$2" == "view" && "$4" == "--repo" && "$6" == "--json" ]]; then
    if [[ "$3" == "404" ]]; then
        printf 'GraphQL: Could not resolve to a PullRequest with the number of 404. (repository.pullRequest)\n' >&2
        exit 1
    fi
    jq -cn --argjson number "$3" --arg fields "$7" \
        '{number: $number, title: "stub"} | with_entries(select(.key as $key | $fields | split(",") | index($key)))'
    exit 0
fi

if [[ $# -eq 7 && "$1" == "pr" && "$2" == "comment" && "$4" == "--body" && "$6" == "--repo" ]]; then
    printf 'gh-stub: commented on pull request %s\n' "$3"
    exit 0
fi

printf 'gh-stub: unsupported invocation: %s\n' "$*" >&2
exit 1
