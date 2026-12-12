#!/usr/bin/env bash
# Install into the local Codex runtime, on the host or inside its container.
set -eu
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cfg=${CODEX_HOME:-$HOME/.codex}
mkdir -p "$cfg"
cfg=$(cd "$cfg" && pwd)
command -v jq >/dev/null || { echo 'sbx-rules needs jq' >&2; exit 1; }
f="$cfg/hooks.json"
# Validate before copying anything. Keep all unrelated hooks and metadata.
if [ -e "$f" ]; then
  jq -e 'type == "object" and ((.hooks // {}) | type == "object")' "$f" >/dev/null
fi
mkdir -p "$cfg/bin" "$cfg/hooks/sbx-rules" "$cfg/lib/sbx-rules"
cp "$root/files/home/.codex/bin/gh-codex" "$cfg/bin/gh-codex"
cp "$root/files/home/.codex/hooks/"* "$cfg/hooks/sbx-rules/"
cp "$root/lib/"*.sh "$cfg/lib/sbx-rules/"
chmod 0755 "$cfg/bin/gh-codex" "$cfg/hooks/sbx-rules/"*.sh

tmp=$(mktemp "$cfg/hooks.json.XXXXXX")
trap 'rm -f "$tmp"' EXIT
# Single-quote the path for the shell, including literal apostrophes in HOME.
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
session="bash $(quote "$cfg/hooks/sbx-rules/session-start.sh")"
banner="bash $(quote "$cfg/hooks/sbx-rules/require-github-banner.sh")"
draft="bash $(quote "$cfg/hooks/sbx-rules/require-draft-pr.sh")"
jq -n --arg session "$session" --arg banner "$banner" --arg draft "$draft" \
  --slurpfile old <(if [ -e "$f" ]; then cat "$f"; else echo '{}'; fi) '
  def replace_ours($new):
    map(.hooks = [.hooks[] | select(.command != $session and .command != $banner and .command != $draft)])
    | map(select(.hooks | length > 0))
    | . + $new;
  ($old[0])
  | .hooks.SessionStart = ((.hooks.SessionStart // []) | replace_ours([
      {hooks: [{type: "command", command: $session}]}]))
  | .hooks.PreToolUse = ((.hooks.PreToolUse // []) | replace_ours([
      {matcher: "Bash", hooks: [
        {type: "command", command: $banner},
        {type: "command", command: $draft}]}]))
  ' >"$tmp"
mv "$tmp" "$f"
printf 'Installed sbx-rules in %s. Restart local Codex and review/trust these hooks with /hooks.\n' "$cfg"
