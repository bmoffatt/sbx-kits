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
# Say which check failed, as an annotation CI shows without opening the log.
set -E
trap 'echo "::error file=kits/tmux-pane-bell/tests/pane-bell.test.sh,line=$LINENO::pane-bell test failed at line $LINENO: $BASH_COMMAND"
    "${server[@]}" list-panes -a -F "#{pane_id} #{pane_current_command} [#{pane_title}] bell=#{@bell}" 2>&1 || true' ERR

export HOME="$tmp/home" CODEX_HOME="$tmp/codex" CLAUDE_CONFIG_DIR="$tmp/claude"
mkdir -p "$HOME" "$CODEX_HOME" "$CLAUDE_CONFIG_DIR" "$tmp/etc/codex"
echo '{"hooks":{"Notification":[{"hooks":[{"type":"command","command":"existing-claude"}]}]},"theme":"auto"}' > "$CLAUDE_CONFIG_DIR/settings.json"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"existing-codex"}]}]}}' > "$CODEX_HOME/hooks.json"
echo 'notify = ["existing-notifier"]' > "$CODEX_HOME/config.toml"
system_hooks="$tmp/etc/codex/hooks.json"
echo '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"existing-managed"}]}]}}' > "$system_hooks"
rules_installer="$kit/../rules/scripts/install-codex-managed.sh"
overlay="$kit/files/usr/local"
install_hook="$overlay/lib/sbx-tmux-pane-bell/install-hook"
bell="$overlay/bin/tmux-pane-bell"

cp "$CODEX_HOME/hooks.json" "$tmp/user-hooks.json"
"$install_hook" "$CLAUDE_CONFIG_DIR/settings.json" Notification
"$install_hook" "$CLAUDE_CONFIG_DIR/settings.json" PreToolUse AskUserQuestion
"$rules_installer" "$system_hooks"
"$install_hook" "$system_hooks" Stop
cp "$CLAUDE_CONFIG_DIR/settings.json" "$tmp/claude.json"
cp "$system_hooks" "$tmp/codex.json"
"$install_hook" "$CLAUDE_CONFIG_DIR/settings.json" Notification
"$install_hook" "$CLAUDE_CONFIG_DIR/settings.json" PreToolUse AskUserQuestion
"$install_hook" "$system_hooks" Stop
"$rules_installer" "$system_hooks"
cmp "$CLAUDE_CONFIG_DIR/settings.json" "$tmp/claude.json"
cmp "$system_hooks" "$tmp/codex.json"
cmp "$CODEX_HOME/hooks.json" "$tmp/user-hooks.json"
jq -e '.theme == "auto" and [.hooks.Notification[].hooks[].command] ==
    ["existing-claude", "/usr/local/bin/tmux-pane-bell"] and
    .hooks.PreToolUse == [{matcher: "AskUserQuestion", hooks: [{type: "command",
      command: "/usr/local/bin/tmux-pane-bell"}]}]' "$tmp/claude.json"
jq -e '.hooks.SessionStart[0].hooks[0].command == "existing-managed" and
    .hooks.SessionStart[1].hooks[0].command ==
      "PLUGIN_ROOT=/usr/local/lib/sbx-rules /bin/bash \"/usr/local/lib/sbx-rules/scripts/sync-codex.sh\"" and
    [.hooks.Stop[].hooks[].command] == ["/usr/local/bin/tmux-pane-bell"] and
    [.hooks.PreToolUse[].hooks[].command] == [
      "/bin/bash \"/usr/local/lib/sbx-rules/files/home/.codex/hooks/require-github-banner.sh\"",
      "/bin/bash \"/usr/local/lib/sbx-rules/files/home/.codex/hooks/require-draft-pr.sh\""
    ]' "$system_hooks"
[[ $(stat -c %a "$system_hooks") == 644 ]]
grep -Fx 'notify = ["existing-notifier"]' "$CODEX_HOME/config.toml"

"${server[@]}" -f /dev/null new-session -d -s test -n first
# The kits draw nothing for an alert: load the tmux kit's config, then the
# example of showing one, the way a user's own config comes after the kit's.
"${server[@]}" source-file "$kit/../tmux/files/etc/tmux.conf"
[[ $("${server[@]}" show-options -gv set-titles-string) == '#T' ]]
! "${server[@]}" show-options -gv pane-border-format | grep -F '@bell'
"${server[@]}" source-file "$kit/examples/tmux-bell.conf"
"${server[@]}" split-window -dh
format=$("${server[@]}" show-options -gv pane-border-format)
pane_flag() { "${server[@]}" display-message -p -t "$1" '#{@bell}'; }
# The title the tmux kit sends out to an enclosing terminal or host tmux.
out_title() { "${server[@]}" display-message -p -t %0 '#{T:set-titles-string}'; }
[[ $(out_title) != '🔔 '* ]]

TMUX="$tmp/tmux.sock,0,0" TMUX_PANE=%1 "$bell" </dev/null
[[ $(pane_flag %1) == 1 && -z $(pane_flag %0) ]]
"${server[@]}" display-message -p -t %1 "$format" | grep -F '#[fg=red,reverse,bold]'
# A pending alert in another pane puts a bell on the outgoing title.
[[ $(out_title) == '🔔 '* ]]
# The bell also rings in the pane, so tmux flags the window and tells its client.
for _ in {1..30}; do
    [[ $("${server[@]}" display-message -p -t %1 '#{window_bell_flag}') == 1 ]] && break
    sleep 0.1
done
[[ $("${server[@]}" display-message -p -t %1 '#{window_bell_flag}') == 1 ]]
"${server[@]}" select-pane -t %1
[[ -z $(pane_flag %1) ]]
[[ $(out_title) != '🔔 '* ]]

"${server[@]}" select-pane -t %0
"${server[@]}" send-keys -t %1 "env -u TMUX -u TMUX_PANE setsid --wait '$bell' </dev/null >/dev/null 2>&1" Enter
for _ in {1..30}; do
    [[ $(pane_flag %1) == 1 ]] && break
    sleep 0.1
done
[[ $(pane_flag %1) == 1 && -z $(pane_flag %0) ]]
# The marker title is not doubled on the way out, with the alert or without.
[[ $("${server[@]}" display-message -p -t %1 '#{T:set-titles-string}') == '🔔 agent' ]]
"${server[@]}" select-pane -t %1
[[ $("${server[@]}" display-message -p -t %1 '#{T:set-titles-string}') == 'agent' ]]
"${server[@]}" select-pane -t %0
"${server[@]}" set-option -pt %1 @bell 1
"${server[@]}" new-window -d -n second
"${server[@]}" set-option -pt %2 @bell 1
"${server[@]}" select-window -t :second
[[ -z $(pane_flag %2) && $(pane_flag %1) == 1 ]]

# Two pending alerts are counted on the outgoing title, so a tmux holding this
# one in a pane sees the title change for the second alert as well.
"${server[@]}" select-window -t :first
"${server[@]}" set-option -pt %2 @bell 1
[[ $(out_title) == '🔔2 '* ]]
"${server[@]}" set-option -pu -t %2 @bell
[[ $(out_title) == '🔔 '* ]]
"${server[@]}" set-option -pu -t %1 @bell
[[ $(out_title) != '🔔'* ]]

# Coming in, that title marks the pane only when its count goes up: a second
# alert marks it again, a title that merely changes does not.
title_state() { "${server[@]}" display-message -p -t %1 '#{@bell}/#{@bell-seen}'; }
set_title() {
    printf '\033]2;%s\033\\' "$1" > "$("${server[@]}" display-message -p -t %1 '#{pane_tty}')"
    for _ in {1..30}; do
        [[ $(title_state) == "$2" ]] && return
        sleep 0.1
    done
    echo "title '$1': state $(title_state), want $2" >&2
    return 1
}
set_title 'idle' /0
set_title '🔔 first alert' 1/1
"${server[@]}" set-option -pu -t %1 @bell
set_title '🔔 spinner frame' /1
"${server[@]}" display-message -p -t %1 '#{pane_title}' | grep -Fx '🔔 spinner frame'
set_title '🔔2 second alert' 1/2
"${server[@]}" set-option -pu -t %1 @bell
set_title '🔔 one cleared' /1
set_title 'idle' /0

# Codex can run its hooks in a daemon shared by several Codex terminals, whose
# TMUX_PANE is that of the terminal that started it. The helper finds the
# session's pane by its title instead: "thread | dir", a spinner in front
# while a turn runs, as it still does when the Stop hook fires.
cat > "$CODEX_HOME/session_index.jsonl" <<'INDEX'
{"id":"session-one","thread_name":"First thread"}
{"id":"session-two","thread_name":"Old name"}
{"id":"session-two","thread_name":"Second [*] thread"}
{"id":"session-three","thread_name":"Second [*] thread"}
INDEX
# Panes count as Codex by their command's name. The stand-in is bash under
# that name, waiting on a builtin: a coreutils sleep can be one multi-call
# binary that refuses a name it does not know.
mkdir "$tmp/bin"
ln -s "$(command -v bash)" "$tmp/bin/codex"
fake_codex="'$tmp/bin/codex' --norc --noprofile -c 'read -r _'"
"${server[@]}" new-window -d -n codex "$fake_codex"
"${server[@]}" split-window -d -t :codex "$fake_codex"
"${server[@]}" split-window -d -t :codex "$fake_codex"
mapfile -t cx < <("${server[@]}" list-panes -t :codex -F '#{pane_id}')
[[ ${#cx[@]} == 3 ]]
for _ in {1..30}; do
    [[ $("${server[@]}" list-panes -t :codex -F '#{pane_current_command}' | sort -u) == codex ]] && break
    sleep 0.1
done
[[ $("${server[@]}" list-panes -t :codex -F '#{pane_current_command}' | sort -u) == codex ]]
titles() {
    for i in 0 1 2; do "${server[@]}" select-pane -t "${cx[i]}" -T "$1"; shift; done
}
# The daemon's pane (%0) and the three Codex panes: which are marked after a Stop.
codex_stop() {
    for p in %0 "${cx[@]}"; do "${server[@]}" set-option -pu -t "$p" @bell; done
    printf '{"session_id":"%s","transcript_path":"%s/rollout.jsonl","hook_event_name":"Stop"}' \
        "$1" "${2:-$CODEX_HOME/sessions}" |
        TMUX="$tmp/tmux.sock,0,0" TMUX_PANE=%0 "$bell"
    echo "$(pane_flag %0):$(pane_flag "${cx[0]}")/$(pane_flag "${cx[1]}")/$(pane_flag "${cx[2]}")"
}

# The pane showing the session's thread, spinning or not, and under its latest name.
titles 'First thread | work' '⠼ Second [*] thread | work' 'unrelated | work'
[[ $(codex_stop session-one) == :1// ]]
[[ $(codex_stop session-two) == :/1/ ]]
# Two sessions with the same thread name: the one mid-turn is the one stopping.
titles 'First thread | work' '⠼ Second [*] thread | work' 'Second [*] thread | other'
[[ $(codex_stop session-two) == :/1/ ]]
titles 'First thread | work' 'Second [*] thread | work' '⠋ Second [*] thread | other'
[[ $(codex_stop session-three) == ://1 ]]
# A first turn ends before the thread is named; the title is the prompt. The
# spinning pane that shows no other session's thread is taken.
titles '⠼ First thread | work' 'Second [*] thread | work' '⠋ what is the capital of ... | work'
[[ $(codex_stop session-new) == ://1 ]]
# Nothing to tell panes apart by: the hook's own TMUX_PANE stands.
titles 'First thread | work' 'Second [*] thread | work' 'Second [*] thread | other'
[[ $(codex_stop session-two) == 1:// ]]
titles '⠼ hi | work' 'Second [*] thread | work' '⠋ hi | other'
[[ $(codex_stop session-new) == 1:// ]]
titles 'First thread | work' 'plain title' '⠋ no separator'
[[ $(codex_stop session-new) == 1:// ]]
# A payload that is not Codex's (Claude has a session too) is never looked up.
titles 'First thread | work' '⠼ Second [*] thread | work' '⠋ hi | work'
[[ $(codex_stop session-new /somewhere/else) == 1:// ]]
