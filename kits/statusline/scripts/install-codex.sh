#!/usr/bin/env bash
# Run on the host/container where the local Codex app server runs.
set -eu
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
command -v codex >/dev/null || { echo 'sbx-statusline needs codex' >&2; exit 1; }
python=$(command -v python3) || { echo 'sbx-statusline needs Python 3.9+' >&2; exit 1; }
"$python" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else "Python 3.9+ required")'
codex features list | awk '$1 == "tui_extensions_statusline" {found=1} END {exit !found}' || {
  echo 'Update Codex: this version does not support custom MCP statuslines.' >&2
  exit 1
}
cfg=${CODEX_HOME:-$HOME/.codex}
mkdir -p "$cfg"
cfg=$(cd "$cfg" && pwd)
cp "$root/files/home/.codex/statusline.py" "$cfg/statusline.py"
# MCP sanitizes inherited environment variables; keep the sandbox indicator.
codex mcp add sbx-statusline --env "IS_SANDBOX=${IS_SANDBOX:-0}" -- "$python" -u "$cfg/statusline.py"
codex features enable tui_extensions_statusline
printf 'Restart the Codex TUI, open /statusline, choose a status line provider, and select sbx statusline.\n'
