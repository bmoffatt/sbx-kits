#!/usr/bin/env bash
# Claude Code statusline.
# Reads the session JSON on stdin and renders two lines:
#   line 1: OS icon, directory, worktree marker, git branch, lines +/-, PR
#   line 2: model, context, memory/load, cost, rate limits
# Both adapt to the terminal width: line 1 sheds detail and line 2 wraps onto
# a third row only when it would not fit.
# Glyphs: swap the glyph vars below if your font lacks them.
set -uo pipefail
shopt -s extglob   # vwidth() strips colour codes with an extglob pattern

MARGIN=3          # columns left free at the right edge of the terminal
PATH_PARTS=3      # most path components shown for the directory (1 = just its name)
BRANCH_GLYPH='⎇'
SEP='│'
BAR_FULL='█'      # rate-limit gauge, filled cell
BAR_EMPTY='░'     # rate-limit gauge, empty cell
BAR_CELLS=5       # gauge width
RESET_GLYPH='→'   # reads as "resets in"
# Nerd Font glyphs, as UTF-8 bytes (private use area, so literals are fragile)
OS_MAC=$'\xef\x85\xb9'    # U+F179 apple: host
OS_LINUX=$'\xef\x85\xbc'  # U+F17C tux: non-sandbox linux
OS_SANDBOX=$'\xef\x8c\x88' # U+F308 docker whale: sandbox guest (IS_SANDBOX=1)
OS_OTHER='?'
WT_GLYPH=$'\xef\x86\xbb'  # U+F1BB tree: the directory is a git worktree

json=$(cat)

# ---- one jq pass -> tab-separated fields ----------------------------------
read -r -d '' JQ <<'JQ_EOF'
def epoch:
  if . == null then ""
  elif type == "number" then (if . > 1e12 then (. / 1000 | floor) else (. | floor) end)
  elif type == "string" then (try fromdateiso8601 catch "")
  else "" end;
def i: if . == null then "" else (. | round) end;

[ (.model.display_name // "?")
, (.effort.level // "")
, (.fast_mode // false)
, (.workspace.current_dir // .cwd // "")
, (.workspace.project_dir // "")
, (.context_window.used_percentage | i)
, (.context_window.total_input_tokens // 0)
, (.context_window.context_window_size // 0)
, (.cost.total_cost_usd // 0)
, (.cost.total_duration_ms // 0)
, (.cost.total_lines_added // 0)
, (.cost.total_lines_removed // 0)
, (.rate_limits.five_hour.used_percentage | i)
, (.rate_limits.five_hour.resets_at | epoch)
, (.rate_limits.seven_day.used_percentage | i)
, (.rate_limits.seven_day.resets_at | epoch)
, (.agent.name // "")
, (.output_style.name // "")
, (.worktree.name // "")
, (.pr.url // "")
, (.pr.number // "")
, (.thinking.enabled // true)
] | map(tostring) | join("\u001f")
JQ_EOF

IFS=$'\x1f' read -r MODEL EFFORT FAST CWD PROJDIR CTXPCT CTXTOK CTXMAX \
  COST DURMS ADDED REMOVED FH_PCT FH_RESET SD_PCT SD_RESET \
  AGENT STYLE WORKTREE PR_URL PR THINKING \
  < <(printf '%s' "$json" | jq -r "$JQ" 2>/dev/null)

[[ -z "${MODEL:-}" ]] && { printf 'claude'; exit 0; }

# ---- colors ---------------------------------------------------------------
R=$'\033[0m'; B=$'\033[1m'; D=$'\033[2m'
c() { printf '\033[38;5;%sm' "$1"; }
GRAY=$(c 245); BLUE=$(c 111); CYAN=$(c 80); PINK=$(c 176)
GREEN=$(c 114); YELLOW=$(c 221); RED=$(c 203); TAN=$(c 180)

# green under 60%, yellow under 85%, red above
heat() { local p=${1:-0}; if ((p >= 85)); then c 203; elif ((p >= 60)); then c 221; else c 114; fi; }

# fill gauge: filled cells in the heat color, remainder dim
bar() {
  local p=${1:-0} col=${2:-} filled i out
  ((p > 100)) && p=100; ((p < 0)) && p=0
  filled=$(( (p * BAR_CELLS + 50) / 100 ))          # round to nearest cell
  ((filled == 0 && p > 0)) && filled=1               # any usage shows something
  ((filled >= BAR_CELLS && p < 100)) && filled=$((BAR_CELLS - 1))  # full bar means spent
  ((filled > BAR_CELLS)) && filled=$BAR_CELLS
  out="$col"
  for ((i = 0; i < filled; i++)); do out+="$BAR_FULL"; done
  out+="${D}${GRAY}"
  for ((i = filled; i < BAR_CELLS; i++)); do out+="$BAR_EMPTY"; done
  printf '%s' "${out}${R}"
}

# ---- formatters -----------------------------------------------------------
fmt_k() { local n=${1:-0}
  if   ((n >= 10000000)); then printf '%dM'    $((n/1000000))
  elif ((n >= 1000000));  then printf '%d.%dM' $((n/1000000)) $(((n%1000000)/100000))
  elif ((n >= 100000));   then printf '%dk'    $((n/1000))
  elif ((n >= 1000));     then printf '%d.%dk' $((n/1000))    $(((n%1000)/100))
  else printf '%d' "$n"; fi; }

fmt_dur() { local s=$(( ${1:-0} / 1000 ))
  if   ((s >= 3600)); then printf '%dh%02dm' $((s/3600)) $((s%3600/60))
  elif ((s >= 60));   then printf '%dm' $((s/60))
  else printf '%ds' "$s"; fi; }

fmt_left() { # seconds remaining -> "2h14m" / "18m"
  local s=${1:-0}; ((s < 0)) && s=0
  if   ((s >= 86400)); then printf '%dd%02dh' $((s/86400)) $((s%86400/3600))
  elif ((s >= 3600));  then printf '%dh%02dm' $((s/3600))  $((s%3600/60))
  else printf '%dm' $(( (s+59)/60 )); fi; }

fmt_g() { # bytes -> "1.2" (GiB, one decimal)
  local t=$(( ${1:-0} * 10 / 1073741824 ))
  printf '%d.%d' $((t/10)) $((t%10)); }

# ---- width ----------------------------------------------------------------
# Claude Code runs this without a terminal of its own, so $COLUMNS is usually
# unset and /dev/tty fails. Walk up the parent processes to the first one that
# has a tty (Claude Code itself) and ask that terminal for its size.
# STATUSLINE_COLS overrides, mostly for testing. Sets COLS (empty if unknown).
term_cols() {
  COLS=""
  local v pid=$PPID ppid tty
  for v in "${STATUSLINE_COLS:-}" "${COLUMNS:-}"; do
    [[ $v =~ ^[0-9]+$ ]] && ((v > 0)) && { COLS=$v; return; }
  done
  for _ in 1 2 3 4 5 6; do
    ((pid > 1)) || break
    read -r ppid tty < <(ps -o ppid=,tty= -p "$pid" 2>/dev/null) || break
    if [[ -n "$tty" && "$tty" != "?" && "$tty" != "??" && -e "/dev/$tty" ]]; then
      read -r _ v < <(stty size <"/dev/$tty" 2>/dev/null)
      [[ $v =~ ^[0-9]+$ ]] && COLS=$v
      return
    fi
    pid=$ppid
  done
}

# Visible width of a string that carries colour codes -> REPLY. Known multibyte
# glyphs are swapped for one placeholder per cell, so the count is right even
# when the locale is C and ${#s} would count bytes.
vwidth() {
  local s=$1
  s=${s//$'\033'\[+([0-9;])m/}
  s=${s//"⚡"/xx}   # emoji presentation, two cells
  s=${s//@("$BRANCH_GLYPH"|"$SEP"|"$BAR_FULL"|"$BAR_EMPTY"|"$RESET_GLYPH"|"…"|"$OS_MAC"|"$OS_LINUX"|"$OS_SANDBOX"|"$WT_GLYPH")/x}
  REPLY=${#s}
}

trunc() { T=$1; (($2 < ${#T})) && T="${T:0:$2-1}…"; }   # trunc STR MAX -> $T

seg=()   # line 2 segments (line 1 is the OS/directory/git line, built below)

# ---- OS symbol: tells the macOS host from the Linux sandbox at a glance ----
if [[ "${IS_SANDBOX:-}" == "1" ]]; then
  os="$(c 39)${OS_SANDBOX}${R}"                # docker blue
else
  case "$OSTYPE" in
    darwin*) os="$OS_MAC" ;;
    linux*)  os="$(c 220)${OS_LINUX}${R}" ;;   # bright yellow: the filled tux reads dark otherwise
    *)       os="$OS_OTHER" ;;
  esac
fi

host_seg=""
if [[ "${IS_SANDBOX:-}" == "1" ]]; then   # sandbox name, right after the whale
  host="${HOSTNAME:-$(hostname 2>/dev/null)}"
  host_seg=" ${GRAY}(${host%%.*})${R}"
fi

# ---- line 1: OS + directory + git -----------------------------------------
# The directory is shown with its parents: $HOME collapses to "~", and when the
# path has more components than fit, the leading ones become "…/". parts holds
# the components; root is "/" for an absolute path outside $HOME.
p=${CWD:-/}
if [[ -n "${HOME:-}" && ( "$p" == "$HOME" || "$p" == "$HOME"/* ) ]]; then p="~${p#"$HOME"}"; fi
root=""; parts=()
if [[ "$p" == "/" ]]; then
  parts=("/")
else
  if [[ "$p" == /* ]]; then root="/"; p=${p#/}; fi
  IFS=/ read -ra parts <<<"$p"
fi
nparts=${#parts[@]}

# path_prefix N -> $PFX: the parents to show before the directory name when N
# components are shown in all.
path_prefix() {
  local n=$1 start i
  PFX=""
  ((n <= 1 && nparts > 1)) && return   # just the name, no parents and no "…/"
  if ((n >= nparts)); then PFX=$root; start=0; else PFX="…/"; start=$((nparts - n)); fi
  for ((i = start; i < nparts - 1; i++)); do PFX+="${parts[i]}/"; done
}

br=""; dirty=""
if br=$(git -C "$CWD" symbolic-ref --quiet --short HEAD 2>/dev/null) \
  || br=$(git -C "$CWD" rev-parse --short HEAD 2>/dev/null); then
  [[ -n $(git -C "$CWD" status --porcelain --untracked-files=no 2>/dev/null | head -c1) ]] && dirty="${YELLOW}*${R}"
fi

# pack SEP SEPW PIECE... -> ROWS[]: the pieces packed greedily onto rows of at
# most W cells, SEP between pieces on a row (SEPW cells wide). OVER=1 when a
# single piece is wider than W on its own, which wrapping cannot fix.
pack() {
  local sep=$1 sepw=$2 s w cur="" curw=0
  shift 2
  ROWS=(); OVER=0
  for s in "$@"; do
    vwidth "$s"; w=$REPLY
    if [[ -z "$cur" ]]; then
      cur=$s; curw=$w
    elif ((curw + sepw + w <= W)); then
      cur+="${sep}${s}"; curw=$((curw + sepw + w))
    else
      ROWS+=("$cur"); ((curw > W)) && OVER=1
      cur=$s; curw=$w
    fi
  done
  if [[ -n "$cur" ]]; then ROWS+=("$cur"); ((curw > W)) && OVER=1; fi
}

# build_line1 WT HOST BMAX DMAX NPATH -> ROWS/OVER: line 1 as separate pieces
# (location, branch, +/-, PR) packed onto as many rows as the width needs.
#   WT:   1 shows the worktree marker after the directory, 0 drops it
#   HOST: 1 shows the sandbox name
#   BMAX/DMAX: longest branch / directory name before it is cut with an ellipsis
#   NPATH: path components shown for the directory
build_line1() {
  local pcs=() loc="$os"
  (($2)) && loc+="$host_seg"
  path_prefix "$5"; trunc "${parts[nparts-1]}" "$4"
  loc+=" "; [[ -n "$PFX" ]] && loc+="${D}${BLUE}${PFX}${R}"
  loc+="${BLUE}${T}${R}"
  # a tree after the directory marks a git worktree, ahead of the branch
  (($1)) && [[ -n "$WORKTREE" ]] && loc+=" ${GREEN}${WT_GLYPH}${R}"
  pcs+=("$loc")
  if [[ -n "$br" ]]; then
    trunc "$br" "$3"; pcs+=("${D}${GRAY}${BRANCH_GLYPH}${R} ${PINK}${T}${R}${dirty}")
  fi
  # lines changed this session, kept beside the branch they landed on
  if ((ADDED > 0 || REMOVED > 0)); then
    pcs+=("${GREEN}+${ADDED}${R}${D}/${R}${RED}-${REMOVED}${R}")
  fi
  # the full pull request URL; just #N if the session JSON carries no url
  if [[ -n "$PR_URL" ]]; then pcs+=("${D}${GRAY}${PR_URL}${R}")
  elif [[ -n "$PR" ]]; then pcs+=("${D}${GRAY}#${PR}${R}"); fi
  pack " " 1 "${pcs[@]}"
}

# Usable width, then the first form of line 1 that fits. Each step is "WT HOST
# BMAX DMAX MAXROWS", fullest first:
#   - one row with everything;
#   - wrap onto a second row rather than cut any name;
#   - only then cut the branch and directory name, down to a few characters;
#   - and last, drop the sandbox name, which ranks above both of them.
# The parent path is opportunistic: at each step it uses as many components as
# fit (up to PATH_PARTS), so showing more of it never costs anything else.
term_cols
W=999; [[ -n "$COLS" ]] && W=$((COLS - MARGIN))
for lv in "1 1 999 999 1" \
          "1 1 999 999 2" "1 1 16 999 2" \
          "1 1 14 14 2" "1 1 12 12 2" "1 1 10 10 2" "1 1 8 8 2" "1 1 6 6 2" "1 1 4 4 2" \
          "1 0 12 14 2" "0 0 12 14 2"; do
  set -- $lv; maxrows=$5
  for ((np = PATH_PARTS; np >= 1; np--)); do
    build_line1 $1 $2 $3 $4 $np
    ((OVER == 0 && ${#ROWS[@]} <= maxrows)) && break 2
  done
done
line1=${ROWS[0]}
for ((i = 1; i < ${#ROWS[@]}; i++)); do line1+=$'\n'"${ROWS[i]}"; done

# ---- model / effort / mode ------------------------------------------------
m="${CYAN}${B}${MODEL}${R}"
[[ -n "$EFFORT" && "$EFFORT" != "null" ]] && m+="${D}${GRAY} ${EFFORT}${R}"
[[ "$FAST" == "true" ]] && m+=" ${YELLOW}⚡${R}"
[[ "$THINKING" == "false" ]] && m+=" ${D}${GRAY}nothink${R}"
[[ -n "$AGENT" ]] && m+=" ${PINK}@${AGENT}${R}"
[[ -n "$STYLE" && "$STYLE" != "default" && "$STYLE" != "null" ]] && m+=" ${D}${GRAY}${STYLE}${R}"
seg+=("$m")

# ---- context window -------------------------------------------------------
if [[ -n "$CTXPCT" && "$CTXMAX" -gt 0 ]]; then
  hc=$(heat "$CTXPCT")
  seg+=("${D}${GRAY}ctx${R} ${hc}${CTXPCT}%${R} ${D}${GRAY}$(fmt_k "$CTXTOK")/$(fmt_k "$CTXMAX")${R}")
fi

# ---- memory / load --------------------------------------------------------
# Memory prefers the cgroup v2 figures (what the sandbox was allocated), then
# falls back to /proc/meminfo, where used = total - available. A cgroup with no
# limit ("max") borrows the machine total. Neither exists on macOS, which has its
# own source (sysctl and vm_stat) in the load block below.
mem_used=""; mem_max=""
if [[ -r /sys/fs/cgroup/memory.current ]]; then
  read -r mem_used < /sys/fs/cgroup/memory.current 2>/dev/null
  read -r mem_max < /sys/fs/cgroup/memory.max 2>/dev/null
fi
if [[ ! $mem_used =~ ^[0-9]+$ || ! $mem_max =~ ^[0-9]+$ ]] && [[ -r /proc/meminfo ]]; then
  mt=""; ma=""
  while read -r k v _; do
    case $k in MemTotal:) mt=$((v * 1024)) ;; MemAvailable:) ma=$((v * 1024)) ;; esac
  done < /proc/meminfo
  if [[ -n "$mt" && -n "$ma" ]]; then
    [[ $mem_used =~ ^[0-9]+$ ]] || mem_used=$((mt - ma))
    [[ $mem_max =~ ^[0-9]+$ ]] || mem_max=$mt
  fi
fi

load=""
if [[ -r /proc/loadavg ]]; then
  read -r load _ < /proc/loadavg
elif [[ "$OSTYPE" == darwin* ]]; then
  # One sysctl call gives total memory and load ("{ 1.23 1.45 1.50 }").
  { read -r mem_max; read -r _ load _; } < <(sysctl -n hw.memsize vm.loadavg 2>/dev/null)
  # Used follows Activity Monitor: app memory (anonymous - purgeable) + wired + compressed.
  if [[ $mem_max =~ ^[0-9]+$ ]]; then
    ps=""; an=0; pg=0; wr=0; cp=0
    re='page size of ([0-9]+)'
    while IFS= read -r line; do
      n=${line##*:}; n=${n//[^0-9]/}
      case $line in
        "Mach Virtual"*) [[ $line =~ $re ]] && ps=${BASH_REMATCH[1]} ;;
        "Anonymous pages:"*) an=${n:-0} ;;
        "Pages purgeable:"*) pg=${n:-0} ;;
        "Pages wired down:"*) wr=${n:-0} ;;
        "Pages occupied by compressor:"*) cp=${n:-0} ;;
      esac
    done < <(vm_stat 2>/dev/null)
    [[ -n "$ps" ]] && mem_used=$(( (an - pg + wr + cp) * ps ))
  fi
fi

sys=""
if [[ $mem_used =~ ^[0-9]+$ && $mem_max =~ ^[0-9]+$ ]] && ((mem_max > 0)); then
  hc=$(heat $((mem_used * 100 / mem_max)))
  sys="${D}${GRAY}mem${R} ${hc}$(fmt_g "$mem_used")${R}${D}${GRAY}/$(fmt_g "$mem_max")G${R}"
fi
if [[ "$load" =~ ^[0-9.]+$ ]]; then
  [[ -n "$sys" ]] && sys+="  "
  sys+="${D}${GRAY}load${R} ${load}"
fi
[[ -n "$sys" ]] && seg+=("$sys")

# ---- cost / duration ------------------------------------------------------
seg+=("${TAN}\$$(printf '%.2f' "$COST")${R} ${D}${GRAY}$(fmt_dur "$DURMS")${R}")

# ---- rate limits ----------------------------------------------------------
now=$(date +%s)
lim=""
for pair in "5h:$FH_PCT:$FH_RESET" "7d:$SD_PCT:$SD_RESET"; do
  IFS=: read -r label pct reset <<<"$pair"
  [[ -z "$pct" ]] && continue
  hc=$(heat "$pct")
  # %2d keeps the width stable so the line does not jitter as usage climbs
  part="${D}${GRAY}${label}${R} $(bar "$pct" "$hc") ${hc}$(printf '%2d' "$pct")%${R}"
  if [[ -n "$reset" && "$reset" =~ ^[0-9]+$ ]]; then
    part+=" ${D}${GRAY}${RESET_GLYPH}$(fmt_left $((reset - now)))${R}"
  fi
  [[ -n "$lim" ]] && lim+="  "
  lim+="$part"
done
[[ -n "$lim" ]] && seg+=("$lim")

# ---- join -----------------------------------------------------------------
# Pack the segments onto as few rows as fit: one row when the terminal is wide
# enough, wrapping to more when it is not. Nothing is dropped.
pack " ${D}${GRAY}${SEP}${R} " 3 "${seg[@]}"   # 3 = " │ "

printf '%s' "$line1"
for r in "${ROWS[@]}"; do printf '\n%s' "$r"; done
