## GitHub publishing

Publish text to GitHub through `$CODEX_HOME/bin/gh-codex` (default
`~/.codex/bin/gh-codex`). Write only your own text to a file, without banners or
markers, then run the wrapper with that file and a gh command:

```sh
~/.codex/bin/gh-codex FILE pr create --title "..." --draft
~/.codex/bin/gh-codex FILE pr comment 12
~/.codex/bin/gh-codex FILE pr review 12 --comment
~/.codex/bin/gh-codex FILE pr edit 12
~/.codex/bin/gh-codex FILE issue edit 12
~/.codex/bin/gh-codex FILE comment-edit <comment-or-review-URL>
~/.codex/bin/gh-codex FILE api repos/{owner}/{repo}/pulls/12/comments/34/replies
```

- The wrapper adds a Codex banner with the calling model, optional effort, and
  sandbox name. Do not invent missing attribution metadata.
- Edits replace only this host's `<!-- codex:begin/end id=... -->` block, or
  append a block after a separator. Preserve user text, Claude blocks, and other
  hosts' Codex blocks. For changes outside your block, give the user replacement
  text to paste. If only other owners' blocks exist, ask whether to append your
  own block or supply replacement text. Report when the wrapper appends one.
- If a block is damaged or duplicated, give the user the proposed text to paste;
  do not bypass the wrapper.
- Open pull requests as drafts. Use `gh pr ready` only when the user asks.
- Reads and actions without published text (labels, merges, body-less approvals)
  can use gh directly. The shell hooks do not cover GitHub MCP tools or other
  HTTP clients; use the wrapper for publishing text through those routes too.
