# Shared guard: caller supplies cmd, ghc, program, and rule.
gh='(^|[^[:alnum:]_.-])gh[[:space:]]+'

if [[ $cmd =~ $gh ]]; then
  # Heredoc bodies and quoted strings are data, not commands: drop them, so writing
  # a file or a commit message that mentions `gh pr comment` isn't taken for one.
  bare=$(printf '%s\n' "$cmd" | awk '
    doc != "" { l = $0; if (strip) sub(/^\t+/, "", l); if (l == doc) doc = ""; next }
    { print
      if (match($0, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/)) {
        d = substr($0, RSTART, RLENGTH); sub(/^[^<]/, "", d); strip = (d ~ /^<<-/)
        sub(/^<<-?[ \t]*["\047]?/, "", d); doc = d } }' |
    sed -E "s/'[^']*'//g; s/\"([^\"\\\\]|\\\\.)*\"//g")

  posts='(pr|issue)[[:space:]]+(create|comment)([[:space:]]|$)'
  edits='(pr[[:space:]]+(edit|review)|issue[[:space:]]+edit)([[:space:]]|$)'
  body_flag='(^|[[:space:]])(-b|--body|-F|--body-file|--fill|--fill-first|--fill-verbose)([[:space:]=]|$)'
  api='api([[:space:]]|$)'
  # gh api sends text only through a body field, --input, or a GraphQL mutation;
  # `--json body` and `--jq '{body: ...}'` are reads.
  api_body="(-f|-F|--field|--raw-field)[[:space:]=]+['\"]?body=|(^|[[:space:]])--input([[:space:]=]|$)|mutation.*body"

  blocked=0
  if [[ $bare =~ $gh$posts ]]; then blocked=1
  elif [[ $bare =~ $gh$edits ]] && [[ $bare =~ $body_flag ]]; then blocked=1
  elif [[ $bare =~ $gh$api ]] && [[ $cmd =~ $api_body ]]; then blocked=1
  fi
  if [ $blocked = 1 ]; then
    cat >&2 <<EOF
Blocked by the github-banner hook: publish text on GitHub with $program, not gh. Write only your own text (no banner, no markers) to a file, then for example:
  $ghc FILE pr create --title "..." --draft
  $ghc FILE pr comment 12
  $ghc FILE pr review 12 --request-changes
  $ghc FILE pr edit 12                            (the description)
  $ghc FILE comment-edit <comment URL>
  $ghc FILE api repos/{owner}/{repo}/pulls/12/comments/34/replies
It adds this session's banner and never changes anyone else's text. To change the user's text, give them the new text to paste instead. See $rule.
EOF
    exit 2
  fi
fi
