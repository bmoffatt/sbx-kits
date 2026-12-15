# tmux-pane-bell

Claude notifications, Claude questions (`AskUserQuestion`) and completed
Codex turns raise a signal on the tmux pane they came from. The kit does two
things and draws nothing itself:

- It rings the terminal bell in that pane. tmux needs no config for this: it
  flags the window (`!`, when it is not the current one) and passes the bell
  to its client, so a terminal or a host tmux holding the session flags it
  too.
- It sets the pane option `@bell`, for a tmux config that wants to show
  which pane it was. [Showing the alert](#showing-the-alert) has an example.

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

## Local Claude and Codex

Install from the `bmoffatt/sbx-kits` marketplace:

- Claude Code: `/plugin install sbx-tmux-pane-bell@sbx-kits`
- Codex CLI: `codex plugin add sbx-tmux-pane-bell@sbx-kits`

Restart the agent. In Codex, trust the plugin's hook with `/hooks`. If you
previously registered the standalone script as a Claude hook or a Codex
`notify` command, remove that registration to avoid duplicate alerts.

The helper marks the pane through its tmux socket when available. Without
one (an agent in a sandbox, seen from a tmux on the host) it sets the pane
title to `🔔 agent` and rings the bell.

Several Codex terminals can share one background daemon, which runs the
hooks with the environment of whichever terminal started it. So for Codex
the helper does not trust `TMUX_PANE` alone, and Codex records no link from
a session to its terminal, so it goes by the pane title. A Codex terminal
titles its pane `thread | dir` (the first prompt, until the thread is named)
with a spinner in front while a turn runs, and the Stop hook fires before
the turn ends. The helper marks the Codex pane that still has its spinner
and shows the session's thread, which it looks up in Codex's
`session_index.jsonl` (this needs `jq`). For a first turn, not yet named, it
takes the spinning pane that shows no other session's thread.

It falls back to `TMUX_PANE`, the pane of the terminal that started the
daemon, when that leaves no pane or more than one: two Codex panes
finishing a turn at the same moment with the same thread name, or both on
their first turn.

## Showing the alert

What an alert looks like, and when it clears, is your tmux config's to say.
[`examples/tmux-bell.conf`](examples/tmux-bell.conf) is one to start from:

- a pane title starting with `🔔 ` marks the pane, for agents that could
  only signal through the title;
- selecting or focusing the pane clears `@bell`;
- the pane's border label turns into a red block while `@bell` is set;
- the title tmux sends out starts with the bell while any pane has an alert,
  and counts them past one (`🔔 title`, `🔔2 title`, ...), so a tmux holding
  this one in a pane can mark that pane the same way. It marks the pane only
  when the count goes up: a second alert behind the same title marks it
  again, and a title that merely changes (an agent's spinner) does not.

Keep it as a file of its own, sandbox-safe like a key bindings file (no host
paths, no plugins), and use the one file in both places:

```tmux
# host ~/.tmux.conf
set -g pane-border-status top
source-file ~/.tmux.bell.conf
```

```sh
# into a sandbox, with the tmux kit's conf arg (one file, so concatenate)
sbx run claude --kit docker.io/bmoffatt/sbx-tmux:latest \
  --kit-arg "conf=$(cat ~/.tmux.keys.conf ~/.tmux.bell.conf | base64 | tr -d '\n')" \
  --kit docker.io/bmoffatt/sbx-tmux-pane-bell:latest --name my-project
```
