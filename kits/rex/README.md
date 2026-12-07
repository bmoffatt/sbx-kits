## sbx-rex

Part of [`bmoffatt/sbx-kits`](https://github.com/bmoffatt/sbx-kits). A mixin that installs the [Rex](https://superlogical.com) CLI in the sandbox and keeps a Rex server running for the `agent` account, so the Rex app can attach to the sandbox with nothing to do inside it. There is no host-side plugin; this kit is sandbox only.

### Use

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-rex:latest --name my-project
```

`sbx run claude` (or `codex`) starts the agent **in the Rex server**, as a Rex session, so it keeps running when the terminal goes away and shows in the Rex app for anyone who attaches. Rex has no terminal client of its own, so the `sbx run` terminal just says where the agent is and waits for it, exiting with the agent's exit status; Ctrl-C leaves it running. Running the same `sbx run --name my-project` again attaches to the same session instead of starting a second agent, while `sbx run --name my-project -- "summarise the open PRs"` (a different command) starts another session beside it. Shims in `/opt/sbx-rex/bin` do this (below), and only for the launch sbx makes: the agent runs directly with no terminal (headless runs, hooks), inside Rex already (teammates, subagents, a shell in a pane), or with `SBX_REX_OFF=1`.

Check the server from inside the sandbox:

``` sh
rex server status
rex ls
```

### Attaching the Rex app

Set up sbx's ssh access once on the host (`sbx setup ssh`), then add the sandbox in the Rex app as:

- `ssh://my-project.sbx`, by sandbox name, or
- `ssh://<sandbox-id>@sbx_cloud`, by sandbox id.

The server has no network listener. It is on a unix socket, `/run/user/1000/rex/server.sock`, reached through the sandbox, and Rex panes get `TERM=xterm-rex`.

### What ships

- Rex's own Debian package, installed by the install hook with `dpkg -i` from a copy that ships in the image, so creating the sandbox needs no network and no approval for Rex's hosts. It is pinned to Rex 1.0.1 by version and a sha256 per architecture (amd64 and arm64), and the build also checks that the package says it is that version and arch, so a kit tag is always the same Rex. The package puts `/usr/bin/rex`, `/usr/bin/rex-open`, the `rex` and `xterm-rex` terminfo entries and `/etc/ssh/ssh_config.d/50-rex.conf` in place (`ssh` out of a Rex terminal announces `xterm-256color` to hosts without the terminfo). Its systemd units are there too and unused: the sandbox has no systemd.
- Rex's apt source (`/etc/apt/sources.list.d/rex.sources`, the `stable` channel), its signing keyring (`/etc/apt/keyrings/rex-archive-keyring.gpg`, pinned by sha256) and the apt pin that keeps Debian's unrelated `rex` (a Perl tool) from replacing it (`/etc/apt/preferences.d/rex`), the same three things Rex's `install.sh` sets up on Debian. So Rex is an ordinary installed package and `sudo apt update && sudo apt upgrade` move it past the pin.
- `/usr/local/bin/sbx-rex-start`, run by the startup hook as `agent`: makes sure `/run/user/<uid>` exists, then `rex server start`. That is idempotent, so it runs on every start of the sandbox, which is how the server is back after a restart. The hook names the proxy, CA bundle, sandbox identity and `gh` credential variables in its `env:`, because a hook's environment is deny-by-default and the server's panes inherit the server's environment, not the client's: without them, nothing in a Rex pane could reach the network.
- A network policy: the `runtime` phase allows `pkgs.superlogical.com` and `dl.superlogical.com` (the first redirects to the second, which serves the index and the packages), for `apt update`. Nothing at create reaches the network, so there is no `install` phase. `blob.superlogical.com` is left out: only Rex's `--tarball` install and release API use it. `apt update` also refreshes the base's own sources (`deb.debian.org`, `dhi.io`) and fails if any one can't be reached; those are the base's to allow.
- `/opt/sbx-rex/bin/sbx-rex-shim`, linked as `claude` and `codex`, first on PATH for sbx's launch shell (the install hook adds `/opt/sbx-rex/bin` to `/etc/sandbox-persistent.sh`, which that shell sources; on an image without that file the agent simply starts bare). It runs the real binary with `rex new <agent> --shell=none`, in the launch directory, and hands it the environment sbx launched the agent with (its credentials, proxy and sandbox variables), because a Rex terminal otherwise gets the server's. If the server can't be started it runs the agent directly and says so. Once the agent exits it removes the session if nothing else is in it; after a Ctrl-C detach, the emptied session stays until you `rex kill` it. Like the tmux kit's shims, it claims the agent's launch, so use one or the other.
- An install hook that runs `rex skill setup`, which adds Rex's skill to `~/.claude/skills` and a session-start hook to `~/.claude/settings.json` (merged, the rest of the file is kept). It runs at creation, before the session starts, because Claude Code reads `settings.json` when it starts. **`~/.claude/skills` can be your host's shared skills mount, so this writes to the host's skills too.** If it fails, the sandbox still starts, with a warning.

### Updating Rex

In the sandbox: `sudo apt update && sudo apt upgrade`.

In the kit: bump `REX_VERSION` and the two `.deb` sha256 pins in `sbx-rex.dockerfile` (the `SHA256:` lines for `rex` in the [arm64](https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-arm64/Packages) and [amd64](https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-amd64/Packages) indexes) and `version:` in `sbx-rex.yaml`. The repo lists only recent builds, so an old pin can stop downloading; `tests/rex.test.sh` checks the pins, and the keyring's, against the repo and fails when they've gone stale.
