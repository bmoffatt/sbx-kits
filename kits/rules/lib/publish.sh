#!/usr/bin/env bash
# Shared publishing and ownership logic. Sourced by gh-claude and gh-codex.
die() { printf '%s: %s\n' "$PROGRAM" "$1" >&2; exit 2; }
usage() { printf 'Usage: %s FILE pr|issue|api ... | FILE comment-edit URL\n' "$PROGRAM" >&2; exit 2; }
[ $# -ge 3 ] || usage
command -v jq >/dev/null || die "needs jq"
file=$1
shift
[ -f "$file" ] || die "text file $file not found"
TEXT=$(cat "$file"; printf x)
TEXT=${TEXT%x}

host=${HOSTNAME:-$(hostname 2>/dev/null)}
host=${host%%.*}
BANNER=$BASE
[ -n "$model" ] && BANNER+=" · $model"
[ -n "$effort" ] && BANNER+=" · $effort"
[ "${IS_SANDBOX:-}" = 1 ] && [ -n "$host" ] && BANNER+=" · sbx $host"
# The block's owner: the sandbox (or host) name, which outlives model and effort changes.
ID=$(printf '%s' "${host:-$AGENT}" | tr -c 'A-Za-z0-9._-' '-')

# ---- the merge ----------------------------------------------------------------------
# $1 = current text ("" for a new post). Prints the text to publish, or dies. When an
# edit finds no block of this sandbox's, it says so on stderr, naming the other
# same-agent blocks it left alone, so the caller can tell the user.
merge() {
  local out
  out=$(jq -n -c --arg old "$1" --arg text "$TEXT" --arg file "$file" --arg id "$ID" --arg banner "$BANNER" --arg base "$BASE" --arg agent "$AGENT" --arg label "$LABEL" --arg program "$PROGRAM" '
    def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
    def is_hr: test("^ {0,3}([-*_])( *\\1){2,}\\s*$");
    ($text | trim) as $t0
    # A banner added by habit is dropped; the wrapper writes the current one.
    | (if ($t0 | startswith($base)) then ($t0 | sub("^[^\n]*"; "") | trim) else $t0 end) as $t
    | "<!-- \($agent):begin id=\($id) -->" as $b
    | "<!-- \($agent):end id=\($id) -->" as $e
    | ([$b, $banner, "", $t, "", $e] | join("\n")) as $block
    | ($old | split("\n")) as $l
    | [range(0; $l | length) | select(($l[.] | trim) == $b)] as $bi
    | [range(0; $l | length) | select(($l[.] | trim) == $e)] as $ei
    | [$l[] | trim | capture("^<!-- \($agent):begin id=(?<id>\\S+) -->$") | .id | select(. != $id)] as $others
    | if $t == "" then {error: "\($file) is empty"}
      elif ($t | test("<!-- *(claude|codex):(begin|end)")) then
        {error: "the text contains an agent begin/end marker. Write only your own text; \($program) adds the markers and the banner."}
      elif ($bi | length) == 0 and ($ei | length) == 0 then
        if ($old | trim) == "" then {body: $block}
        else ($old | sub("\\s+$"; "")) as $o
          # The user may already have ended their text with a separator.
          | (if ($o | split("\n") | last | is_hr) then {body: "\($o)\n\n\($block)"}
             else {body: "\($o)\n\n---\n\n\($block)"} end)
          + {note: ("no block for id=\($id) in the current text, so a new one was appended at the end."
              + if ($others | length) > 0 then
                  " Left untouched: the \($label) blocks of \($others | unique | map("id=" + .) | join(", ")). If the user wanted one of those changed, tell them and give them replacement text to paste."
                else "" end)}
        end
      elif ($bi | length) == 1 and ($ei | length) == 1 and $bi[0] < $ei[0] then
        {body: ($l[:($bi[0])] + [$block] + $l[($ei[0] + 1):] | join("\n"))}
      else
        {error: "the current text has a damaged or duplicated block for id=\($id) (begin markers: \($bi | length), end markers: \($ei | length)). Leave it alone and give the user the full new text to paste in by hand."}
      end') || die "jq failed"
  if jq -e 'has("error")' <<<"$out" >/dev/null; then
    die "$(jq -r .error <<<"$out")"
  fi
  if jq -e 'has("note")' <<<"$out" >/dev/null; then
    printf '%s: %s\n' "$PROGRAM" "$(jq -r .note <<<"$out")" >&2
  fi
  jq -j .body <<<"$out"
}

tmp=$(mktemp "${TMPDIR:-/tmp}/gh-agent.XXXXXX")
trap 'rm -f "$tmp"' EXIT
publish() { # $1 = current text
  local body
  body=$(merge "$1" && printf x) || exit 2
  printf '%s' "${body%x}" >"$tmp"
}

# Flags that would pass text past the wrapper.
reject_body_flags() {
  local a
  for a in "$@"; do
    case $a in
      -b | --body | --body=* | -F | --body-file | --body-file=* | -f | --fill | --fill-first | --fill-verbose | -e | --editor | -w | --web)
        die "don't pass $a: the text comes from FILE." ;;
      --edit-last)
        die "--edit-last isn't supported: use $PROGRAM FILE comment-edit <comment URL>." ;;
    esac
  done
}

# ---- gh api ---------------------------------------------------------------------------
# $1 = endpoint, $2 = default method, rest = gh api args
api() {
  local endpoint=$1 method=$2 a old json
  shift 2
  local rest
  rest=()
  while [ $# -gt 0 ]; do
    a=$1
    shift
    case $a in
      -X | --method) method=${1:-}; [ $# -gt 0 ] && shift ;;
      --method=*) method=${a#*=} ;;
      -X?*) method=${a#-X} ;;
      --input | --input=*) die "don't pass --input: the text comes from FILE." ;;
      *body=*) die "don't pass a body field: the text comes from FILE." ;;
      *) rest+=("$a") ;;
    esac
  done
  method=$(printf '%s' "$method" | tr '[:lower:]' '[:upper:]')
  # Opening a pull request: always as a draft.
  if [ "$method" = POST ] && [[ $endpoint =~ ^/?repos/[^/]+/[^/]+/pulls/?$ ]]; then
    case " ${rest[*]-} " in
      *draft=false* | *draft=0*) die "pull requests are opened as drafts: drop draft=false." ;;
      *draft=true* | *draft=1*) ;;
      *) rest+=(-F draft=true) ;;
    esac
  fi
  old=""
  case $method in
    POST) ;;
    PATCH | PUT)
      json=$(gh api "$endpoint" 2>/dev/null) || die "couldn't read $endpoint to merge the edit. Retry."
      old=$(jq -j '.body // ""' <<<"$json"; printf x)
      old=${old%x} ;;
    *) die "method $method publishes no text." ;;
  esac
  publish "$old"
  # Print the comment's URL, as `gh pr comment` does, unless the caller filters.
  case " ${rest[*]-} " in
    *" --jq "* | *" -q "* | *" --jq="* | *" --template "* | *" -t "*) ;;
    *) rest+=(--jq '.html_url // .url // empty') ;;
  esac
  gh api "$endpoint" -X "$method" ${rest[@]+"${rest[@]}"} -F "body=@$tmp"
}

# ---- dispatch ---------------------------------------------------------------------------
case "$1 $2" in
  "pr create")
    # Pull requests are only ever opened as drafts; the user marks them ready.
    reject_body_flags "${@:3}"
    draft=""
    for a in "${@:3}"; do
      case $a in
        -d=false | -d=0 | --draft=false | --draft=0) die "pull requests are opened as drafts: drop $a." ;;
        -d | --draft | -d=* | --draft=*) draft=1 ;;
      esac
    done
    publish ""
    if [ -n "$draft" ]; then gh "$@" --body-file "$tmp"; else gh "$@" --draft --body-file "$tmp"; fi ;;
  "issue create" | "pr comment" | "issue comment" | "pr review")
    reject_body_flags "${@:3}"
    publish ""
    gh "$@" --body-file "$tmp" ;;
  "pr edit" | "issue edit")
    reject_body_flags "${@:3}"
    target=""
    [ $# -ge 3 ] && [[ $3 != -* ]] && target=$3
    repo=()
    prev=""
    for a in "${@:3}"; do
      case $prev in -R | --repo) repo=(-R "$a") ;; esac
      case $a in --repo=*) repo=(-R "${a#*=}") ;; esac
      prev=$a
    done
    json=$(gh "$1" view $target ${repo[@]+"${repo[@]}"} --json body 2>/dev/null) ||
      die "couldn't read the current $1 description to merge the edit. Retry."
    old=$(jq -j '.body // ""' <<<"$json"; printf x)
    publish "${old%x}"
    gh "$@" --body-file "$tmp" ;;
  "comment-edit "*)
    url=$2
    re='^https://github\.com/([^/]+)/([^/]+)/(pull|issues)/([0-9]+)#'
    if [[ $url =~ ${re}issuecomment-([0-9]+)$ ]]; then
      api "repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/issues/comments/${BASH_REMATCH[5]}" PATCH
    elif [[ $url =~ ${re}discussion_r([0-9]+)$ ]]; then
      api "repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/comments/${BASH_REMATCH[5]}" PATCH
    elif [[ $url =~ ${re}pullrequestreview-([0-9]+)$ ]]; then
      api "repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[4]}/reviews/${BASH_REMATCH[5]}" PUT
    else
      die "comment-edit takes a comment URL: .../pull/N#issuecomment-ID, #discussion_rID or #pullrequestreview-ID."
    fi ;;
  "api "*)
    endpoint=$2
    shift 2
    api "$endpoint" POST "$@" ;;
  *) usage ;;
esac
