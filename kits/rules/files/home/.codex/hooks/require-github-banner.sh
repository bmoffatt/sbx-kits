#!/usr/bin/env bash
# Codex PreToolUse adapter. Bash hooks also cover exec_command.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../lib/sbx-rules"
[ -d "$lib" ] || lib="$here/../../lib/sbx-rules"
# Source checkout; installed copies keep the library next to bin/ and hooks/.
[ -d "$lib" ] || lib="$here/../../../../lib"
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
program=gh-codex
ghc=${CODEX_HOME:-$HOME/.codex}/bin/$program
rule='the sbx-rules SessionStart instructions'
source "$lib/check-github-command.sh"

[[ $cmd == *gh-codex* ]] || exit 0
model=$(jq -r '.model // empty' <<<"$input")
prefix=$(printf 'export GH_CODEX_MODEL=%q; ' "$model")
jq -c --arg p "$prefix" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
    updatedInput: (.tool_input + {command: ($p + .tool_input.command)})}}' <<<"$input"
