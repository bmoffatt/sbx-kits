# sbx-kits

My [sbx](https://docs.docker.com/ai/sandboxes/) (Docker Sandboxes) kits, one directory each under `kits/`. Every kit ships two ways from the same files: an sbx kit published to Docker Hub, and a Claude Code plugin from this repo's marketplace for Claude Code on the host.

| Kit | What it does | sbx kit | Claude Code plugin |
| --- | --- | --- | --- |
| [`statusline`](kits/statusline) | Two-row Claude/Codex statusline: directory, git, model, context, memory/load, cost, rate-limit gauges | `docker.io/bmoffatt/sbx-statusline` | `sbx-statusline` |
| [`rules`](kits/rules) | Claude rules; shared GitHub publishing hooks for Claude and local Codex | `docker.io/bmoffatt/sbx-rules` | `sbx-rules` |
| [`tmux`](kits/tmux) | Shells and agents in a tmux session; agent teams as split panes | `docker.io/bmoffatt/sbx-tmux` | (sandbox only) |
| [`tmux-pane-bell`](kits/tmux-pane-bell) | Coral pane alerts for Claude notifications and Codex turn completion | `docker.io/bmoffatt/sbx-tmux-pane-bell` | `sbx-tmux-pane-bell` |
| [`rex`](kits/rex) | The Rex CLI, and a Rex server running for the `agent` account, ready for the Rex app | `docker.io/bmoffatt/sbx-rex` | (sandbox only) |

## Use

In a sandbox (v3 kits compose with each other; sbx rejects a mix of v1/v2 and v3):

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-statusline:latest --kit docker.io/bmoffatt/sbx-rules:latest --name my-project
```

On the host:

``` text
/plugin marketplace add bmoffatt/sbx-kits
/plugin install sbx-statusline@sbx-kits
/plugin install sbx-rules@sbx-kits
```

Each kit's README has the details.

For local Codex (on a host or inside its container), install both plugins from the Git marketplace:

```sh
codex plugin marketplace add bmoffatt/sbx-kits
codex plugin add sbx-rules@sbx-kits
codex plugin add sbx-statusline@sbx-kits
codex features enable tui_extensions_statusline
```

These Git commands require a ref containing the Codex plugin manifests. To test an unpublished checkout, use `codex plugin marketplace add /absolute/path/to/sbx-kits` instead of the first command. To install a published branch, use `codex plugin marketplace add bmoffatt/sbx-kits --ref BRANCH`.

Restart Codex, review/trust the rule hooks with `/hooks`, and start a new conversation so their `SessionStart` hook installs `gh-codex`. In `/statusline`, choose **Choose a status line provider** → **sbx statusline**. The footer feature is experimental. Requires Bash, jq, Python 3.9+, and authenticated gh for publishing; Git supplies the footer's repository details.

The Codex catalog is `.agents/plugins/marketplace.json`; each kit has separate `.codex-plugin` and `.claude-plugin` manifests. Codex loads its own hooks and bundled MCP provider from the installed plugin cache. Refresh the Git source with `codex plugin marketplace upgrade sbx-kits`, then re-run the two `codex plugin add` commands to update the cached plugins. Review changed hooks when Codex requests it.

Alternatively, install the GitHub banner and draft-PR hooks directly from a checkout:

```sh
bash kits/rules/scripts/install-codex.sh
```

Restart Codex and review/trust the hooks with `/hooks`. See [local Codex setup](kits/rules/README.md#local-codex) for paths and attribution details.

For the two-row Codex terminal footer:

```sh
bash kits/statusline/scripts/install-codex.sh
```

Restart the TUI and choose **sbx statusline** in `/statusline` → **Choose a status line provider**. This uses Codex's experimental custom statusline feature; see the [Codex statusline setup](kits/statusline/README.md#local-codex).

Use either the plugin or direct-installer route. If switching from the direct installers, remove their three `sbx-rules` commands from `$CODEX_HOME/hooks.json` and run `codex mcp remove sbx-statusline` to prevent duplicate hooks/providers. The plugin's SessionStart hook keeps the same `gh-codex` wrapper path current.

With Codex CLI installed, `python3 tests/codex-plugins.test.py` tests both plugins through a temporary Git server on loopback, using an isolated Codex home. It verifies cached hooks without the source checkout, then starts the real Codex app server to check MCP startup, tool discovery, and footer resource reads.

### If you installed the plugin from `bmoffatt/sbx-statusline`

The repo was renamed to `sbx-kits` and the marketplace with it. Move over once:

``` text
/plugin uninstall sbx-statusline@sbx-statusline
/plugin marketplace remove sbx-statusline
/plugin marketplace add bmoffatt/sbx-kits
/plugin install sbx-statusline@sbx-kits
```

The Docker Hub image names are unchanged.

## Publishing

`.github/workflows/publish.yml` builds every kit on pull requests, and on a push to `main` publishes the kits whose directory changed: `:latest` plus the `version:` from the kit's descriptor. It needs the `DOCKERHUB_USERNAME` variable and `DOCKERHUB_TOKEN` secret on this repo. See [CLAUDE.md](CLAUDE.md) for the layout and how to add a kit.
