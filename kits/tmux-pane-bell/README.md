# tmux-pane-bell

In a split tmux window, Claude notifications, Claude questions
(`AskUserQuestion`) and completed Codex turns turn the originating pane's
border label into a red block and ring the terminal bell in that pane.
Selecting the pane clears its alert.

The bell is what reaches past the sandbox's tmux: tmux passes it to its
client, so a terminal or a host tmux wrapping the session (over ssh, say)
flags the window too. tmux marks a window with `!` only when it is not the
current one.

## Sandbox

```sh
sbx run claude --kit docker.io/bmoffatt/sbx-tmux:latest \
  --kit docker.io/bmoffatt/sbx-tmux-pane-bell:latest --name my-project
```

Use `sbx run codex` for Codex. The mixin adds a Claude `Notification`
hook and a `PreToolUse` hook matching `AskUserQuestion` to `settings.json`
(Claude sends no notification when it asks a question) and a managed Codex `Stop` hook to
`/etc/codex/hooks.json`, preserving existing entries. Codex trusts the system
hook automatically inside the sandbox.

The tmux kit (version 0.1.2 or newer) loads the renderer automatically.
A custom `pane-border-format` can use the per-pane `@bell` option to show
its own alert style. If tmux runs on the host, load the renderer on the
host to display alerts sent across the sandbox boundary: with the tmux kit
(version 0.1.3 or newer) the title the sandbox sends out starts with `🔔 `
while any of its panes has a pending alert, which the renderer matches.

## Local Claude and Codex

Install from the `bmoffatt/sbx-kits` marketplace:

- Claude Code: `/plugin install sbx-tmux-pane-bell@sbx-kits`
- Codex CLI: `codex plugin add sbx-tmux-pane-bell@sbx-kits`

Restart the agent. In Codex, trust the plugin's hook with `/hooks`. If you
previously registered the standalone script as a Claude hook or a Codex
`notify` command, remove that registration to avoid duplicate alerts.

If your tmux config already handles `@bell`, it can display these alerts.
Otherwise, copy [the renderer](files/etc/tmux-pane-bell.conf) to
`~/.config/tmux/tmux-pane-bell.conf` and add these lines to `~/.tmux.conf`:

```tmux
set -g pane-border-status top
source-file ~/.config/tmux/tmux-pane-bell.conf
```

The helper marks the pane through its tmux socket when available. Across a
sandbox boundary it can send an OSC title marker to the enclosing tmux pane
if the terminal forwards it.
