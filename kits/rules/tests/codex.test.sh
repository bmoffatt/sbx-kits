#!/usr/bin/env bash
# Installed Codex hooks and publishing, using fake gh (no network writes).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CODEX_HOME="$tmp/codex's home"
export HOSTNAME=my-project.local IS_SANDBOX=1
unset GH_CODEX_MODEL GH_CODEX_EFFORT
mkdir -p "$CODEX_HOME" "$tmp/bin"
cat >"$CODEX_HOME/hooks.json" <<'EOF'
{"description":"user metadata","hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"echo keep-start"}]}],"PreToolUse":[{"matcher":".*","hooks":[{"type":"command","command":"echo keep-tool"}]}],"Stop":[{"hooks":[{"type":"command","command":"echo keep-stop"}]}]}}
EOF
bash "$root/scripts/install-codex.sh" >/dev/null
cp "$CODEX_HOME/hooks.json" "$tmp/first.json"
bash "$root/scripts/install-codex.sh" >/dev/null
cmp "$tmp/first.json" "$CODEX_HOME/hooks.json"
jq -e '.description == "user metadata" and
  .hooks.SessionStart[0].hooks[0].command == "echo keep-start" and
  .hooks.PreToolUse[0].hooks[0].command == "echo keep-tool" and
  .hooks.Stop[0].hooks[0].command == "echo keep-stop" and
  (.hooks.PreToolUse | length) == 2' "$CODEX_HOME/hooks.json" >/dev/null

session=$(jq -r '.hooks.SessionStart[-1].hooks[0].command' "$CODEX_HOME/hooks.json")
banner=$(jq -r '.hooks.PreToolUse[-1].hooks[0].command' "$CODEX_HOME/hooks.json")
draft=$(jq -r '.hooks.PreToolUse[-1].hooks[1].command' "$CODEX_HOME/hooks.json")
bash -c "$session" >"$tmp/session"
jq -e --arg wrapper "$CODEX_HOME/bin/gh-codex" '
  .hookSpecificOutput.hookEventName == "SessionStart" and
  (.hookSpecificOutput.additionalContext | contains($wrapper))' "$tmp/session" >/dev/null

hook() { # expected-exit hook-command shell-command [model]
  local expected=$1 hook=$2 cmd=$3 model=${4:-gpt-test} rc=0
  jq -n --arg cmd "$cmd" --arg model "$model" '
    {hook_event_name:"PreToolUse", tool_name:"Bash", model:$model,
     tool_input:{command:$cmd, description:"preserve this"}}' |
    bash -c "$hook" >"$tmp/out" 2>"$tmp/err" || rc=$?
  if [ "$rc" != "$expected" ]; then
    printf 'FAIL: expected %s, got %s for %s\n' "$expected" "$rc" "$cmd"
    cat "$tmp/err"
    exit 1
  fi
}
hook 2 "$banner" 'gh pr comment 12 --body hello'
grep -qF "$CODEX_HOME/bin/gh-codex FILE pr comment 12" "$tmp/err"
hook 0 "$banner" 'gh pr view 12 --json body'
[ ! -s "$tmp/out" ]
hook 0 "$banner" 'printf "%s" "gh pr comment 12 --body hello"'
hook 2 "$draft" 'gh pr create --title test'
grep -qF 'gh-codex FILE pr create' "$tmp/err"
hook 0 "$draft" 'gh pr create --title test --draft'
hook 2 "$draft" 'gh api repos/o/r/pulls -f title=test'
hook 2 "$draft" "gh api graphql -f query='mutation { createPullRequest(input:{title:\"test\"}){pullRequest{id}} }'"
hook 0 "$draft" 'gh pr ready 12'

# Fake gh records calls and stores the body it would publish.
export FAKE="$tmp"
cat >"$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >>"$FAKE/calls"
prev=''
for a in "$@"; do
  if [ "$prev" = --body-file ]; then cp "$a" "$FAKE/body"; exit; fi
  case "$a" in body=@*) cp "${a#body=@}" "$FAKE/body"; exit ;; esac
  prev=$a
done
jq -n --rawfile body "$FAKE/body" '{body:$body}'
EOF
chmod +x "$tmp/bin/gh"
export PATH="$CODEX_HOME/bin:$tmp/bin:$PATH"
printf 'Hello.\n' >"$tmp/text.md"
cd "$tmp"
hook 0 "$banner" 'gh-codex text.md pr create --title test' 'gpt-test-child'
jq -e '.hookSpecificOutput.permissionDecision == "allow" and
  .hookSpecificOutput.hookEventName == "PreToolUse" and
  .hookSpecificOutput.updatedInput.description == "preserve this"' "$tmp/out" >/dev/null
bash -c "$(jq -r '.hookSpecificOutput.updatedInput.command' "$tmp/out")"
grep -qF 'pr create --title test --draft --body-file' "$tmp/calls"
grep -qF '🤖 [Codex](https://developers.openai.com/codex) · gpt-test-child · sbx my-project' "$tmp/body"
grep -qF '<!-- codex:begin id=my-project -->' "$tmp/body"

# Same hostname, different agent: preserve both Claude and user text byte for byte.
printf 'User words.  \r\n<!-- claude:begin id=my-project -->\nClaude text.\n<!-- claude:end id=my-project -->\n' >"$tmp/prefix"
cp "$tmp/body" "$tmp/codex-block"
cat "$tmp/prefix" "$tmp/codex-block" >"$tmp/body"
printf '\nUser footer.  \r\n' >>"$tmp/body"
printf 'Updated.\n' >"$tmp/text.md"
GH_CODEX_MODEL=gpt-test-new GH_CODEX_EFFORT=high gh-codex text.md pr edit 12
{
  cat "$tmp/prefix"
  printf '%s\n' '<!-- codex:begin id=my-project -->' \
    '🤖 [Codex](https://developers.openai.com/codex) · gpt-test-new · high · sbx my-project' \
    '' 'Updated.' '' '<!-- codex:end id=my-project -->'
  printf 'User footer.  \r\n'
} >"$tmp/want"
cmp "$tmp/want" "$tmp/body"

# Refuse damaged ownership and user-supplied markers without invoking a write.
printf '<!-- codex:begin id=my-project -->\nBroken.\n' >"$tmp/body"
cp "$tmp/body" "$tmp/before"
if gh-codex text.md pr edit 12 >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
cmp "$tmp/before" "$tmp/body"
for agent in codex claude; do
  printf '<!-- %s:begin id=my-project -->\n' "$agent" >"$tmp/text.md"
  if gh-codex text.md pr comment 12 >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
  cmp "$tmp/before" "$tmp/body"
done

# An untrusted model string must stay data in the rewritten shell command.
hook 0 "$banner" 'gh-codex text.md pr comment 12' 'gpt-$(touch injected)'
rewritten=$(jq -r '.hookSpecificOutput.updatedInput.command' "$tmp/out")
printf 'Safe.\n' >"$tmp/text.md"
bash -c "$rewritten"
[ ! -e "$tmp/injected" ]
grep -qF 'gpt-$(touch injected)' "$tmp/body"

# Claude's plugin sync must install the same shared library for its wrapper.
CLAUDE_PLUGIN_ROOT="$root" CLAUDE_CONFIG_DIR="$tmp/claude" bash "$root/scripts/sync.sh"
GH_CLAUDE_TRANSCRIPT=/dev/null "$tmp/claude/bin/gh-claude" text.md pr comment 12
grep -qF '<!-- claude:begin id=my-project -->' "$tmp/body"

# Invalid existing configuration is not overwritten.
printf '{invalid' >"$CODEX_HOME/hooks.json"
if bash "$root/scripts/install-codex.sh" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
[ "$(cat "$CODEX_HOME/hooks.json")" = '{invalid' ]

# A first installation also works without an existing hooks file.
CODEX_HOME="$tmp/fresh" bash "$root/scripts/install-codex.sh" >/dev/null
jq -e '(.hooks.SessionStart | length) == 1 and
  (.hooks.PreToolUse[0].hooks | length) == 2' "$tmp/fresh/hooks.json" >/dev/null
printf 'Codex installation, hook, attribution, ownership, and draft checks passed\n'
