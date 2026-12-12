#!/usr/bin/env bash
# Codex PreToolUse adapter for draft PRs.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../lib/sbx-rules"
[ -d "$lib" ] || lib="$here/../../lib/sbx-rules"
# Source checkout; installed copies keep the library next to bin/ and hooks/.
[ -d "$lib" ] || lib="$here/../../../../lib"
program=gh-codex
ghc=${CODEX_HOME:-$HOME/.codex}/bin/$program
source "$lib/check-draft-pr.sh"
