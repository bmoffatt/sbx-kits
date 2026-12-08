#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash): pull requests are only ever opened as drafts.
#
# Blocks a command that would open a PR ready for review:
#   - gh pr create without --draft (or -d), or with --draft=false;
#   - gh api POST to repos/OWNER/REPO/pulls without draft=true;
#   - a GraphQL createPullRequest mutation without draft: true.
# gh-claude (~/.claude/bin/gh-claude) adds --draft / draft=true itself, so its
# commands pass. Marking a draft ready (gh pr ready) is left alone: that's a
# deliberate step, not a default.
#
# It keeps a cooperative model consistent; it is not a security boundary.
# Exit 2 blocks the call and sends stderr back to Claude.
# Written for bash 3.2 as well (macOS hosts run the plugin form).
set -u

cmd=$(jq -r '.tool_input.command // empty')
gh='(^|[^[:alnum:]_.-])gh[[:space:]]+'
[[ $cmd =~ $gh ]] || exit 0

# Heredoc bodies and quoted strings are data, not commands (same as the banner hook).
bare=$(printf '%s\n' "$cmd" | awk '
  doc != "" { l = $0; if (strip) sub(/^\t+/, "", l); if (l == doc) doc = ""; next }
  { print
    if (match($0, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/)) {
      d = substr($0, RSTART, RLENGTH); sub(/^[^<]/, "", d); strip = (d ~ /^<<-/)
      sub(/^<<-?[ \t]*["\047]?/, "", d); doc = d } }' |
  sed -E "s/'[^']*'//g; s/\"([^\"\\\\]|\\\\.)*\"//g")

block() {
  cat >&2 <<EOF
Blocked by the draft-PR hook: $1
Pull requests are always opened as drafts; the user marks them ready (or asks you to run gh pr ready). With gh-claude, which adds --draft for you:
  ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/bin/gh-claude FILE pr create --title "..." --draft
EOF
  exit 2
}

# Each gh invocation in the command, on its own line, so a --draft elsewhere in a
# compound command doesn't count for this one.
segments=$(printf '%s\n' "$bare" | awk '{ gsub(/&&|\|\||[;|&]/, "\n"); print }')
while IFS= read -r seg; do
  [[ $seg =~ $gh ]] || continue
  seg=${seg#*"${BASH_REMATCH[0]}"}
  if [[ $seg =~ ^pr[[:space:]]+create([[:space:]]|$) ]]; then
    if [[ $seg =~ (^|[[:space:]])(-d|--draft)=(false|0)([[:space:]]|$) ]] ||
      ! [[ $seg =~ (^|[[:space:]])(-d|--draft)([[:space:]=]|$) ]]; then
      block "gh pr create needs --draft."
    fi
  fi
done <<<"$segments"

# gh api: the endpoint and fields may be quoted, so look at the raw command.
if [[ $bare =~ ${gh}api([[:space:]]|$) ]]; then
  pulls="(^|[[:space:]'\"/])repos/[^/[:space:]]+/[^/[:space:]]+/pulls/?(['\"]|[[:space:]]|$)"
  sends='(^|[[:space:]])(-f|-F|--field|--raw-field|--input)([[:space:]=]|$)|(-X|--method)[[:space:]=]*POST'
  draft="draft=(true|1)(['\"]|[[:space:]]|$)"
  if [[ $cmd =~ $pulls ]] && [[ $cmd =~ $sends ]] && ! [[ $cmd =~ -X[[:space:]=]*GET ]] && ! [[ $cmd =~ $draft ]]; then
    block "opening a PR with gh api needs -F draft=true."
  fi
  if [[ $cmd =~ createPullRequest ]] && ! [[ $cmd =~ draft[[:space:]]*:[[:space:]]*true ]]; then
    block "a createPullRequest mutation needs draft: true."
  fi
fi
exit 0
