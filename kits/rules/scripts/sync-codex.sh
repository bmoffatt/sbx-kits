#!/usr/bin/env bash
# Plugin SessionStart: update the stable wrapper path, then supply instructions.
# Hook registration belongs to the plugin; do not also write user hooks.json.
set -eu
root=${PLUGIN_ROOT:?Codex plugin root is required}
cfg=${CODEX_HOME:-$HOME/.codex}
mkdir -p "$cfg/bin" "$cfg/lib/sbx-rules"
staged=""
trap '[ -z "$staged" ] || rm -f "$staged"' EXIT
sync_file() {
  cmp -s "$1" "$2" 2>/dev/null && return 0
  staged=$(mktemp "$2.XXXXXX")
  cp "$1" "$staged"
  chmod "$3" "$staged"
  mv "$staged" "$2"
  staged=""
}
for file in "$root/lib/"*.sh; do
  sync_file "$file" "$cfg/lib/sbx-rules/$(basename "$file")" 0644
done
sync_file "$root/files/home/.codex/bin/gh-codex" "$cfg/bin/gh-codex" 0755
exec bash "$root/files/home/.codex/hooks/session-start.sh"
