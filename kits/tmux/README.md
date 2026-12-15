## sbx-tmux

Part of [`bmoffatt/sbx-kits`](https://github.com/bmoffatt/sbx-kits). A mixin that puts the sandbox's terminal work in a tmux session named `sbx`: an interactive login shell outside tmux attaches to it, and so does `sbx run claude` or `sbx run codex`, with the agent in a tmux window. Claude's agent teams open as split panes there. There is no host-side plugin; this kit is sandbox only.

### Use

With an agent workload, the agent's own launch is caught:

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-tmux:latest --name my-project
```

With the shell workload and an agent mixin, the login shell lands in tmux and the agent is a command away:

``` sh
sbx run shell --kit docker.io/bmoffatt/sbx-tmux:latest --kit docker.io/sbx/claude-mixin:latest --name my-project
```

`sbx run --name my-project` reattaches either way. With agent arguments it opens a new window for them beside what's running, so a reattach can start more work:

``` sh
sbx run --name my-project -- --worktree fix-tests
sbx run --name my-project -- "summarise the open PRs"
```

From a second host terminal, `sbx exec -it NAME -- sbx-tmux-attach` opens the same session. `prefix d` detaches and leaves everything running.

sbx gives the sandbox `TERM=xterm-256color`, `COLORTERM=truecolor` and a fixed-offset `TZ` whatever the host terminal is, and that works. Two optional `-e` flags at creation improve on it: `-e TERM` when the host is Ghostty (the kit ships the `xterm-ghostty` terminfo, which the base image lacks), and `-e TZ=America/Vancouver` or your IANA zone, so the status-bar clock follows daylight saving.

### Your own key bindings

The kit's config is `/etc/tmux.conf`, deliberately plain. Your additions (`set -g mode-keys vi`, key bindings, options) are `~/.tmux.conf` in the sandbox, which tmux reads after the kit's. The `conf` kit arg puts it there at creation, as a URL or the file itself in base64 (keep that small, it rides in the environment), and every attach sources it again:

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-tmux:latest --kit-arg conf=https://example.com/tmux.keys.conf --name my-project
sbx run claude --kit docker.io/bmoffatt/sbx-tmux:latest --kit-arg "conf=$(base64 < ~/.tmux.keys.conf)" --name my-project
```

A URL is fetched from inside the sandbox, so its host has to be allowed by the sandbox's network policy. Keep a sandbox-safe subset of your host config in its own file, `~/.tmux.keys.conf` say, sourced from your real `~/.tmux.conf`, and send that: anything naming host paths or plugins won't work inside. The arg takes one file, so several are concatenated first: `conf=$(cat ~/.tmux.keys.conf ~/.tmux.bell.conf | base64 | tr -d '\n')`.

### Options

Kit args, passed at creation as `sbx run --kit-arg <name>=<value>` (or `-e` with the env name) and baked in; the same things as flags to `sbx-tmux-attach`, which win:

| Kit arg | Flag | What it does |
| --- | --- | --- |
| `prefix=C-a` | `--prefix C-a` | Prefix key; `C-b` by default. Use `C-a` when the host terminal is itself a tmux with `C-b`. |
| `conf=<URL or base64>` | `--conf FILE\|URL` | Your tmux config, written to `~/.tmux.conf`, see above. The flag also takes a file already in the sandbox. |
| `group=0` | `--no-group` | Plain attach, every client on the same current window. By default each client gets a grouped session with its own current window, so one terminal can stay on a window while another opens new work. Grouped sessions make `tmux list-panes -a` list every pane once per session, which trips tools that key on pane ids (oh-my-codex teams); use `group=0` with those. |
| `cc=1` | `--cc` | Attach in control mode (`tmux -CC`), which iTerm2 turns into native tabs and panes. Only from iTerm2 itself, not from inside another tmux; as a kit arg it applies to every attach, so prefer the flag. |
| `SBX_TMUX_OFF=1` (env) | | The `claude`/`codex` shims run the real binary directly. They also do so with no terminal, or inside tmux already. |

### What ships

- `/etc/tmux.conf`: bash as the pane shell, mouse on, pane titles in the border once a window is split, a status bar (the sandbox name, the windows) only while there is more than one window, agent teams on.
- `/etc/profile.d/sbx-tmux.sh`: interactive login shells outside tmux attach.
- `/usr/local/bin/sbx-tmux-attach`: the attach, with the options above.
- `/opt/sbx-tmux/bin/sbx-tmux-shim`, linked as `claude` and `codex` by the install hook, first on PATH for sbx's launch shell and for login shells.
- `/etc/terminfo/x/xterm-ghostty`, taken from Alpine's `ghostty` package at build.
- A startup hook that sets `teammateMode: auto` in `~/.claude/settings.json`, so teammates open as tmux panes.
