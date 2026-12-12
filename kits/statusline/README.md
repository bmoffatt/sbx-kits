## sbx-statusline

Part of [`bmoffatt/sbx-kits`](https://github.com/bmoffatt/sbx-kits). My Claude Code statusline, on two lines:
directory (with some of its parents), git branch and session lines changed (`+N/-N`) on the first; model, context window, memory and load, cost, and 5h/7d rate-limit gauges on
the second. It ships two ways, both using the same script:

- [Claude Code plugin](#claude-code-plugin-host) for Claude Code running directly on your machine
- [sbx kit](#sbx-claude-sandbox-kit) for Docker sandboxes

There is also a [local Codex version](#local-codex) using Codex's experimental MCP statusline interface.

A leading icon shows where Claude is running: apple on the macOS host, whale plus the sandbox name inside a sandbox,
penguin on other Linux.

When the session is in a git worktree, a green tree glyph (`WT_GLYPH` in the script) follows the directory, just before
the branch. It marks the worktree but doesn't name it.

The line adapts to the terminal width. Claude Code runs the script without a terminal, so it finds the width by walking
up its parent processes to the first one attached to a tty and asking that terminal (`STATUSLINE_COLS` overrides, and
`MARGIN` in the script sets the slack at the right edge). When the full line doesn't fit, line 1 gives way in this
order: it wraps onto a second row (location on the first, branch and `+N/-N` on the second) rather than cut any name; only then are the branch and directory name cut with `…`, down to as little as 4
characters each; and last the sandbox name goes (it ranks above both). Line 2 wraps onto extra rows instead of dropping anything. On a wide terminal it is two lines, as above.

The directory shows up to `PATH_PARTS` components (3 by default, set at the top of the script), with `$HOME` collapsed
to `~` and any leading components that don't fit shown as `…/`, for example `…/sbx-statusline/kits/statusline` or
`~/code/x`. The parents are opportunistic: at each step above it uses as many components as fit, down to just the
directory name, so showing more of the path never costs the branch or sandbox name. Set `PATH_PARTS=1` for
the old name-only look.

Memory comes from the cgroup v2 limit when there is one, else `/proc/meminfo` (used = total minus available). On macOS
it comes from `sysctl hw.memsize` and `vm_stat`, with used computed the way Activity Monitor does (app memory plus
wired plus compressed). Load is the 1-minute average. If a source is missing, that part of the segment is left out.

### Local Codex

Install the bundled MCP provider from the Git marketplace:

```sh
codex plugin marketplace add bmoffatt/sbx-kits
codex plugin add sbx-statusline@sbx-kits
codex features enable tui_extensions_statusline
```

Use a ref containing the Codex manifests, or add the local repo path while testing unpublished changes. Restart the TUI, start a new conversation, and select **sbx statusline** in `/statusline` → **Choose a status line provider**. This route loads the provider directly from the plugin cache; it needs no separate `codex mcp add` or script-copy step. Requires Python 3.9+ on the app-server host. `IS_SANDBOX` and `HOSTNAME` are forwarded to the provider. The Codex manifest explicitly disables the kit's Claude `SessionStart` hook. The MCP declaration uses `cwd: "."` (resolved against the plugin root) and a relative script path; this compatibility format does not expand `${PLUGIN_ROOT}` in its arguments.

Version 1.3.1 fixes the plugin's MCP startup path. To update an installed Git marketplace copy, run `codex plugin marketplace upgrade sbx-kits` and `codex plugin add sbx-statusline@sbx-kits`, then restart the TUI. Before this PR is merged, the marketplace must track the `codex/local-plugins` branch.

If switching from the direct installer below, run `codex mcp remove sbx-statusline` first to remove the standalone server and avoid duplicate providers. To uninstall the plugin, select the built-in footer and run `codex plugin remove sbx-statusline@sbx-kits`.

The Codex provider follows the same two-row layout, using the terminal's theme colors:

```text
🐳 my-project …/workspace/sbx-kits │ ⎇ feature │ Δ +42/-8
GPT … · high │ ctx 42% 42.0k/100.0k │ mem 2.0/8.0G │ load 0.25 │ $1.23 │ 5h ███░░ 62% →1h00m │ 7d █░░░░ 10% →1d00h
```

The OS/worktree glyphs match the Claude script and require a Nerd Font. Rows wrap when the terminal is narrow. Codex controls the layout and refreshes the provider about once per second; git reads are cached for three seconds per working directory and use bounded subprocess timeouts.

For a direct install without the plugin, run on the machine or inside the container **where the connected Codex app server runs**:

```sh
bash kits/statusline/scripts/install-codex.sh
```

Requires Python 3.9+, Git for repository details, and a recent local Codex CLI (tested with 0.175.0). No Python packages or jq are needed for this provider. The installer copies `files/home/.codex/statusline.py` into `$CODEX_HOME/statusline.py` (default `~/.codex/statusline.py`), registers the `sbx-statusline` stdio MCP server with `codex mcp add`, and enables `tui_extensions_statusline` using `codex features enable`. Other configuration stays intact; re-running updates this named server and its script.

Restart the Codex TUI, start a new conversation, then open `/statusline` → **Choose a status line provider** → **sbx statusline**. If you configure the flag manually, it is called **Custom status line** in `/experimental`. Select the provider again if a failed read stopped it; restart its MCP process after updating the Python file. This feature is experimental, so the CLI version matters.

The provider reads the displayed thread's structured snapshot supplied by Codex:

- Model, reasoning effort, service tier, context use, cost/credits, and rate limits come from the snapshot. Missing fields are omitted, including cost when Codex doesn't supply it. The gauges show allowance **used**, with reset countdowns.
- Directory, branch, and linked-worktree marker come from that thread's working directory. `Δ +N/-N` is the tracked staged + unstaged diff against HEAD, excluding untracked and binary-file line counts; it is not a count attributed to the session. PR number and session duration are omitted because this snapshot does not supply them.
- Memory and load describe the host/container running the MCP server. Linux prefers a finite cgroup v2 memory limit, otherwise host memory; macOS uses `sysctl` and `vm_stat`.
- No transcript parsing, account-token reads, GitHub queries, or network requests are needed. Unknown or older rendering clients receive a plain-text footer instead of the structured two-row tree.

This follows the [Codex 0.175.0 bundled authoring guide](https://github.com/openai/codex/blob/rust-v0.175.0/codex-rs/skills/src/assets/samples/create-statusline/SKILL.md) and its [snapshot/UI types](https://github.com/openai/codex/blob/rust-v0.175.0/codex-rs/skills/src/assets/samples/create-statusline/references/statusline.d.ts). The published sbx kit still targets the Claude workload; use the installer for an existing Codex container.

```sh
bash kits/statusline/tests/statusline.test.sh
```

To uninstall, choose the built-in provider in `/statusline`, run `codex mcp remove sbx-statusline`, and remove `$CODEX_HOME/statusline.py`. If no other provider needs it, disable the feature with `codex features disable tui_extensions_statusline`.

### Claude Code plugin (host)

Requirements: `jq`, and a [Nerd Font](https://www.nerdfonts.com/) in your terminal for the icons.

``` text
/plugin marketplace add bmoffatt/sbx-kits
/plugin install sbx-statusline@sbx-kits
```

That is the whole setup. A plugin can't set `statusLine` itself, so the plugin ships a `SessionStart` hook
(`scripts/sync.sh`) that runs every session and:

- copies `files/home/.claude/statusline.sh` to `~/.claude/statusline.sh` (so plugin updates reach you)
- merges `statusLine` and `preferredNotifChannel` into `~/.claude/settings.json`, leaving your other keys alone

It overwrites those two settings and the script on every session, so local edits to either are reverted. Start a new
session after installing to see the line. To remove it, uninstall the plugin and delete the `statusLine` key from
`~/.claude/settings.json`.

### sbx Claude sandbox kit

The sbx mixin kit adds the same statusline to a sandbox. It is a [v3 kit](https://github.com/docker/sandbox-kit-spec)
(`sbx-statusline.yaml` plus `sbx-statusline.dockerfile`), so it composes with the v3 `claude` kit but **not** with v1/v2
kits: sbx rejects a sandbox that mixes the two formats. Use the v3 build of any other kit you add alongside it (for
example `docker.io/sbx/git-ssh-sign`). It requires the `claude` kit and `jq` in the sandbox.

Create a sandbox with the kit, from the project directory:

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-statusline:latest --name my-project
```

`docker.io/` is on sbx's default kit allowlist, so no setup is needed. A push to `main` that changes this directory republishes `:latest` to
[Docker Hub](https://hub.docker.com/r/bmoffatt/sbx-statusline), along with a tag for the `version:` in
`sbx-statusline.yaml` (see `.github/workflows/publish.yml`). Bump `version:` when the kit changes.

Later attaches are just `sbx run my-project`. `--kit` applies only when the sandbox is created, so an existing sandbox
must be removed (`sbx rm`) and recreated to pick it up.

#### From a local checkout

sbx builds a kit directory on demand, so there is no registry or push step while iterating:

``` sh
sbx run claude --kit ./kits/statusline --name my-project
```

#### From git instead

sbx only installs kits from allowlisted sources. Add my GitHub account first (this replaces the list, so keep
`docker.io/`):

``` sh
sbx settings set kit.allowedSources '["docker.io/","github.com/bmoffatt/"]'
sbx run claude --kit 'git+https://github.com/bmoffatt/sbx-kits.git#dir=kits/statusline' --name my-project
```
