#!/usr/bin/env bash
# Claude PreToolUse adapter: guard direct writes and pass agent metadata.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../lib/sbx-rules"
# Source checkout; installed copies keep the library next to bin/ and hooks/.
[ -d "$lib" ] || lib="$here/../../../../lib"
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
program=gh-claude
ghc=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/bin/$program
rule=~/.claude/rules/github-banner.md
source "$lib/check-github-command.sh"

[[ $cmd == *gh-claude* ]] || exit 0
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
agent=$(jq -r '.agent_id // empty' <<<"$input")
effort=$(jq -r '.effort.level // empty' <<<"$input")
# A sub-agent's transcript: <session>.jsonl -> <session>/subagents/agent-<id>.jsonl
if [ -n "$agent" ] && [ -f "${transcript%.jsonl}/subagents/agent-$agent.jsonl" ]; then
  transcript=${transcript%.jsonl}/subagents/agent-$agent.jsonl
fi
prefix=$(printf 'export GH_CLAUDE_TRANSCRIPT=%q GH_CLAUDE_EFFORT=%q; ' "$transcript" "$effort")
jq -c --arg p "$prefix" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", updatedInput: (.tool_input + {command: ($p + .tool_input.command)})}}' \
  <<<"$input"
