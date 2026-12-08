#!/usr/bin/env bash
# Tests for files/home/.claude/hooks/require-draft-pr.sh. Needs jq.
#   bash kits/rules/tests/require-draft-pr.test.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
HOOK="$here/../files/home/.claude/hooks/require-draft-pr.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
t() { # case expected-exit command
  local rc
  jq -n --arg c "$3" '{tool_name: "Bash", tool_input: {command: $c}}' | bash "$HOOK" 2>"$tmp/err"
  rc=$?
  if [ "$rc" = "$2" ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL (want %s, got %s): %s\n' "$2" "$rc" "$1"
    sed 's/^/    /' "$tmp/err"
  fi
}

# ---- allowed ----
t "non-gh command" 0 'ls -la'
t "gh read" 0 'gh pr list --draft'
t "pr create --draft" 0 'gh pr create --title t --draft --body-file x.md'
t "pr create -d" 0 'gh pr create -d -t t'
t "pr create --draft=true" 0 'gh pr create --draft=true'
t "gh-claude pr create (adds --draft itself)" 0 '~/.claude/bin/gh-claude x.md pr create --title t'
t "gh pr ready is left alone" 0 'gh pr ready 12'
t "mentioned in a quoted string" 0 'echo "gh pr create --title t"'
t "mentioned in a heredoc" 0 "cat > x.md <<'EOF'
gh pr create --title t
EOF"
t "api read of pulls" 0 'gh api repos/o/r/pulls'
t "api GET with fields" 0 'gh api -X GET repos/o/r/pulls -f state=open'
t "api create as draft" 0 'gh api repos/o/r/pulls -f title=t -f head=b -f base=main -F draft=true'
t "api on a PR's comments" 0 'gh api repos/o/r/pulls/12/comments -f body=x'
t "graphql create as draft" 0 "gh api graphql -f query='mutation { createPullRequest(input: {repositoryId: \"x\", baseRefName: \"main\", headRefName: \"b\", title: \"t\", draft: true}) { pullRequest { url } } }'"

# ---- blocked ----
t "pr create without --draft" 2 'gh pr create --title t --body-file x.md'
t "pr create --fill" 2 'git push -u origin b && gh pr create --fill'
t "pr create --draft=false" 2 'gh pr create --draft=false'
t "--draft on another command doesn't count" 2 'gh pr list --draft; gh pr create --title t'
t "full path to gh" 2 '/usr/bin/gh pr create -t t'
t "api create" 2 'gh api repos/o/r/pulls -f title=t -f head=b -f base=main'
t "api create, quoted endpoint, -X POST" 2 "gh api -X POST '/repos/o/r/pulls' --input pr.json"
t "api create with draft=false" 2 'gh api repos/o/r/pulls -f title=t -F draft=false'
t "graphql create" 2 "gh api graphql -f query='mutation { createPullRequest(input: {title: \"t\"}) { pullRequest { url } } }'"

grep -qF "gh-claude FILE pr create" "$tmp/err" || { fail=$((fail + 1)); echo "FAIL: the message names gh-claude"; }

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
