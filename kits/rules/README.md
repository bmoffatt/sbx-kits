## sbx-rules

Part of [`bmoffatt/sbx-kits`](https://github.com/bmoffatt/sbx-kits). Claude rules and GitHub publishing hooks for Claude Code and local Codex. The shared `lib/` implements publishing, block ownership, and the GitHub command checks; each agent has a small adapter for its paths and metadata.

- [Claude Code plugin](#claude-code-plugin-host) for Claude Code running directly on your machine
- [sbx kit](#sbx-claude-sandbox-kit) for Docker sandboxes
- [Local Codex installer](#local-codex) for a host or a container running the Codex CLI

| Rule | What it does |
| --- | --- |
| `collaborative-editing` | Re-read files before editing and prefer small targeted edits, since the user or other agents may be editing the same files concurrently. |
| `full-urls` | Write links to GitHub issues and PRs (and other resources) as full URLs in what Claude says in the session, so they are clickable and copyable from a terminal. Text written for other destinations (PR bodies, commit messages, Slack) is unaffected. |
| `github-banner` | Publish Claude's text on GitHub (PR descriptions, comments, reviews, and edits) through `gh-claude`, in a block headed by a banner with the model, effort and sandbox, and never touch the user's own text. Pull requests are always opened as drafts. |

### gh-claude and the banner hook

Claude publishes to GitHub through `gh-claude` (`files/home/.claude/bin/gh-claude`, installed as `~/.claude/bin/gh-claude`). Claude writes only its own text to a file; gh-claude wraps it in a block owned by the sandbox and publishes it:

```
<!-- claude:begin id=my-project -->
🤖 [Claude Code](https://claude.com/claude-code) · Opus 5.5 · high · sbx my-project

Claude's text.

<!-- claude:end id=my-project -->
```

The markers are HTML comments, so GitHub shows only the banner and the text. The model and effort are the calling agent's own, including sub-agents: the hook passes gh-claude the agent's transcript (where the model is) and effort level. The name comes from `$HOSTNAME`, up to the first dot (labelled `sbx` when `IS_SANDBOX=1`).

- **New posts** (`pr create`, `pr|issue comment`, `pr review`, `api` POST) are just the block.
- **Edits** (`pr|issue edit`, `comment-edit <URL>`, `api` PATCH/PUT) fetch the current text, replace this sandbox's block where it is, or append one after a `---` (reusing yours if the text already ends with one). Every other line passes through byte for byte. So you can write your own words above or below Claude's block, and other sandboxes' blocks are left alone.
- **Ownership is the block id**, the sandbox name, not the banner text. A new model or effort just updates the banner. A recreated sandbox with the same name keeps its block, and one with a new name adds its own.
- **Damaged blocks** (a missing or duplicated marker) are refused, and Claude gives you the text to paste instead. Claude never edits text outside its block; when you ask it to, it hands you copy-paste. When an edit appends a new block because none is this sandbox's, gh-claude says so and names the other Claude blocks it left alone, so Claude can tell you.

A `PreToolUse` hook (`files/home/.claude/hooks/require-github-banner.sh`) blocks `gh` commands that would post or edit text directly (`gh pr|issue create|comment`, `edit` and `pr review` with a body, `gh api` with a body) and tells Claude to use gh-claude. Reads like `--json body` or `--jq '{body: ...}'` pass. Text in quotes and heredocs is ignored, so writing a file that mentions those commands is fine. For commands that run gh-claude it also prefixes `export GH_CLAUDE_TRANSCRIPT=... GH_CLAUDE_EFFORT=...;` (via `updatedInput`), since only the hook can tell a sub-agent from its parent. It keeps Claude consistent; it isn't a security boundary: `curl`, scripts and MCP GitHub tools can still post. In the plugin the hook is registered through `hooks/hooks.json` and `scripts/sync.sh` copies gh-claude to `~/.claude/bin/`; in the sbx kit the overlay ships both and an install hook merges the hooks into `~/.claude/settings.json`.

### Draft pull requests only

Pull requests are only ever opened as drafts. gh-claude adds `--draft` to `pr create` (and `-F draft=true` to `api repos/OWNER/REPO/pulls`), and refuses `--draft=false`. A second `PreToolUse` hook (`files/home/.claude/hooks/require-draft-pr.sh`) blocks the other ways of opening one ready for review: `gh pr create` without `--draft`, `gh api` POST to `.../pulls` without `draft=true`, and a GraphQL `createPullRequest` without `draft: true`. `gh pr ready` is left alone, so Claude can still mark a PR ready when you ask. Like the banner hook it keeps Claude consistent; it isn't a security boundary.

Tests: `bash kits/rules/tests/gh-claude.test.sh`, `bash kits/rules/tests/require-github-banner.test.sh` and `bash kits/rules/tests/require-draft-pr.test.sh` (need `jq`; `gh` is faked).

### Local Codex

For a Git-backed plugin install:

```sh
codex plugin marketplace add bmoffatt/sbx-kits
codex plugin add sbx-rules@sbx-kits
```

Use a ref containing the Codex manifests, or add the local repo path while testing unpublished changes. Restart Codex, review/trust the plugin hooks with `/hooks`, then start a new conversation. The plugin's `SessionStart` hook copies the wrapper and shared library to `$CODEX_HOME/bin/gh-codex` and `$CODEX_HOME/lib/sbx-rules`, and supplies the publishing instructions. The two `PreToolUse` hooks run from the plugin cache. No user hook registrations are added. Codex uses `hooks/codex.json`; Claude keeps `hooks/hooks.json`.

The plugin requires Bash and jq, plus authenticated gh for publishing. Disable/remove it with `codex plugin remove sbx-rules@sbx-kits`; the copied wrapper/library can be deleted afterwards. If switching from the direct installer below, first remove its three `sbx-rules` command entries from `hooks.json` so the hooks don't run twice.

For a direct installation without a plugin, use the following installer.

Run this from the checkout **on the machine or inside the container that runs Codex**:

```sh
bash kits/rules/scripts/install-codex.sh
```

Requires Bash, jq, and a local Codex version supporting `PreToolUse` command hooks and `updatedInput`. Publishing also requires an authenticated `gh`. The installer uses `$CODEX_HOME`, defaulting to `~/.codex`, and merges its entries into `hooks.json` without replacing unrelated hooks. Re-running it updates the files without duplicating registrations. It does not modify `config.toml` or `AGENTS.md`.

Restart Codex and use `/hooks` to review and trust the installed hooks. If hooks are explicitly disabled, enable `features.hooks` in your Codex configuration. See the [Codex hooks guide](https://developers.openai.com/codex/hooks).

The `SessionStart` hook supplies the publishing instructions. The two `PreToolUse` hooks match `Bash` (including Codex's `exec_command`), require `gh-codex` for publishing text, and enforce draft PRs. Codex rewrites include `permissionDecision: "allow"` alongside `updatedInput`.

```sh
~/.codex/bin/gh-codex /tmp/body.md pr create --title "My change" --draft
~/.codex/bin/gh-codex /tmp/body.md pr edit 12
```

The wrapper produces a separate Codex-owned block:

```text
<!-- codex:begin id=my-project -->
🤖 [Codex](https://developers.openai.com/codex) · <active model> · sbx my-project

Codex's text.

<!-- codex:end id=my-project -->
```

The hook passes the active `model` field directly to the wrapper as `GH_CODEX_MODEL`, including when a different model is calling. It does not parse Claude transcripts or infer the model from the user's default configuration. Codex's documented hook payload has no reasoning-effort field, so effort is omitted by default; `GH_CODEX_EFFORT` is an optional explicit override. Manual wrapper invocations can also set `GH_CODEX_MODEL`.

Codex and Claude keep separate block namespaces even on the same host. Each replaces only its own block, preserving the other agent's blocks and user text. The same damaged-block and draft-PR rules apply to both. These shell checks are consistency guardrails: scripts, HTTP clients, and GitHub MCP tools can bypass them.

The published sbx kit still declares the Claude workload dependency. For a Codex container, use the installer inside that container. Tests run against an isolated Codex home and a fake `gh`; they do not publish to GitHub:

```sh
bash kits/rules/tests/codex.test.sh
```

To uninstall, remove the three `sbx-rules` command entries from `hooks.json`, then remove `bin/gh-codex`, `hooks/sbx-rules`, and `lib/sbx-rules` under your Codex home.

### Claude Code plugin (host)

``` text
/plugin marketplace add bmoffatt/sbx-kits
/plugin install sbx-rules@sbx-kits
```

A plugin can't ship rules, so the plugin ships a `SessionStart` hook (`scripts/sync.sh`) that copies `files/home/.claude/rules/*.md` into `~/.claude/rules/` every session. It overwrites same-named files, so local edits to those are reverted. To remove it, uninstall the plugin and delete the copied files from `~/.claude/rules/`.

### Sandbox kit

In Codex sandboxes, the kit registers its GitHub hooks in
`/etc/codex/hooks.json`. Codex treats these hooks as managed, so they run
without a user approval step. Other registered hooks and their trust settings
are preserved.

```sh
sbx run codex --kit docker.io/bmoffatt/sbx-rules:latest --name my-project
```

The local Codex plugin still uses the approval flow described above. Inside a
sandbox that uses the kit, use the managed hooks alone to avoid duplicate runs.

It is a [v3 kit](https://github.com/docker/sandbox-kit-spec) and composes with the v3 Claude and Codex workloads. It requires `jq`.

``` sh
sbx run claude --kit docker.io/bmoffatt/sbx-rules:latest --name my-project
```

`docker.io/` is on sbx's default kit allowlist, so no setup is needed. A push to `main` that changes this directory republishes `:latest` to [Docker Hub](https://hub.docker.com/r/bmoffatt/sbx-rules), along with a tag for the `version:` in `sbx-rules.yaml`. Bump `version:` when the kit changes. `--kit` applies only when the sandbox is created, so an existing sandbox must be removed (`sbx rm`) and recreated to pick it up.

#### From a local checkout or git

``` sh
sbx run claude --kit ./kits/rules --name my-project
```

sbx only installs git kits from allowlisted sources. Allow this account first (this replaces the list, so keep `docker.io/`):

``` sh
sbx settings set kit.allowedSources '["docker.io/","github.com/bmoffatt/"]'
sbx run claude --kit 'git+https://github.com/bmoffatt/sbx-kits.git#dir=kits/rules' --name my-project
```
