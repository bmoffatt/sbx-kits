#!/usr/bin/env bash
# Add the publishing instructions without changing the user's AGENTS.md.
set -eu
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cfg=${CODEX_HOME:-$HOME/.codex}
instructions=$(cat "$here/github-banner.md")
jq -n --arg text "$instructions" --arg wrapper "$cfg/bin/gh-codex" \
  '{hookSpecificOutput: {hookEventName: "SessionStart",
    additionalContext: ($text + "\nInstalled wrapper: " + $wrapper)}}'
