#!/usr/bin/env bash
# Claude PreToolUse adapter for draft PRs.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../lib/sbx-rules"
# Source checkout; installed copies keep the library next to bin/ and hooks/.
[ -d "$lib" ] || lib="$here/../../../../lib"
program=gh-claude
ghc=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/bin/$program
source "$lib/check-draft-pr.sh"
