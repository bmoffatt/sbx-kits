#!/usr/bin/env bash
set -euo pipefail

kit=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
server=(tmux -S "$tmp/tmux.sock")
cleanup() {
    "${server[@]}" kill-server 2>/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT

export HOME="$tmp/home" CODEX_HOME="$tmp/codex" CLAUDE_CONFIG_DIR="$tmp/claude"
mkdir -p "$HOME" "$CODEX_HOME" "$CLAUDE_CONFIG_DIR"
echo '{"hooks":{"Notification":[{"hooks":[{"type":"command","command":"existing-claude"}]}]},"theme":"auto"}' > "$CLAUDE_CONFIG_DIR/settings.json"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"existing-codex"}]}]}}' > "$CODEX_HOME/hooks.json"
echo 'notify = ["existing-notifier"]' > "$CODEX_HOME/config.toml"
overlay="$kit/files/home/.local"
install_hooks="$overlay/lib/tmux-pane-bell/install-hooks"
bell="$overlay/bin/tmux-pane-bell"

"$install_hooks"
cp "$CLAUDE_CONFIG_DIR/settings.json" "$tmp/claude.json"
cp "$CODEX_HOME/hooks.json" "$tmp/codex.json"
"$install_hooks"
cmp "$CLAUDE_CONFIG_DIR/settings.json" "$tmp/claude.json"
cmp "$CODEX_HOME/hooks.json" "$tmp/codex.json"
jq -e '.theme == "auto" and [.hooks.Notification[].hooks[].command] ==
    ["existing-claude", "\"$HOME/.local/bin/tmux-pane-bell\""]' "$tmp/claude.json"
jq -e '[.hooks.Stop[].hooks[].command] ==
    ["existing-codex", "\"$HOME/.local/bin/tmux-pane-bell\""]' "$tmp/codex.json"
grep -Fx 'notify = ["existing-notifier"]' "$CODEX_HOME/config.toml"

"${server[@]}" -f /dev/null new-session -d -s test -n first
# Load the same config as the tmux kit, substituting the source-tree fragment.
sed "s|/etc/tmux-pane-bell.conf|$kit/files/etc/tmux-pane-bell.conf|" \
    "$kit/../tmux/files/etc/tmux.conf" | "${server[@]}" source-file -
"${server[@]}" split-window -dh
format=$("${server[@]}" show-options -gv pane-border-format)
pane_flag() { "${server[@]}" display-message -p -t "$1" '#{@bell}'; }

TMUX="$tmp/tmux.sock,0,0" TMUX_PANE=%1 "$bell"
[[ $(pane_flag %1) == 1 && -z $(pane_flag %0) ]]
"${server[@]}" display-message -p -t %1 "$format" | grep -F '#[bg=#ff6b6b,fg=black,bold]'
"${server[@]}" select-pane -t %1
[[ -z $(pane_flag %1) ]]

"${server[@]}" select-pane -t %0
"${server[@]}" send-keys -t %1 "env -u TMUX -u TMUX_PANE setsid --wait '$bell' </dev/null >/dev/null 2>&1" Enter
for _ in {1..30}; do
    [[ $(pane_flag %1) == 1 ]] && break
    sleep 0.1
done
[[ $(pane_flag %1) == 1 && -z $(pane_flag %0) ]]
"${server[@]}" new-window -d -n second
"${server[@]}" set-option -pt %2 @bell 1
"${server[@]}" select-window -t :second
[[ -z $(pane_flag %2) && $(pane_flag %1) == 1 ]]
