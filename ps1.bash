#!/usr/bin/env bash
# ps1.bash — a git and GitHub aware bash prompt. https://github.com/roest1/PS1
#
# Source it from ~/.bashrc. Bash 5; git required; gh and jq optional.
#
# Prompt layout:
#   (base) you@host ~/path 🌎 branch 🛡️ #217   2 staged  3 unstaged  1 untracked  🔼2 [5/5 ✅ 1d]
#   $
#
# Left side (PS1): conda env, user@host, path, repo visibility, git
#                  branch, a merge/rebase in progress, branch protection,
#                  the branch's open pull request
# Right side (PROMPT_COMMAND): unmerged files, dirty state, sync, GH Actions
#
# Mid-operation the branch carries git's own state word, spelled the way
# git's contrib git-prompt.sh spells it: `main|MERGING`,
# `feature|REBASE 2/5`, `|CHERRY-PICKING`, `|REVERTING`, `|BISECTING`,
# `|AM`. Files left conflicted by it count as `N unmerged`.
#
# Emoji reference:
#   ✅  All workflows passed        🔼  Ahead (needs push)
#   ❌  Workflow(s) failed          🔽  Behind (needs pull)
#   ⏳  Workflows running           🌎  Public repo
#   🔒  Private or internal repo    🛡️   Branch has protection rules
#
# Diverged shows both arrows at once (🔼2 🔽3). `2 conflicting` beside
# them says merging those commits would conflict, in two files. Its
# ABSENCE means the merge is clean — or that the answer is still being
# computed, for one prompt.
#
# ─── One process per prompt ─────────────────────────────────────────
#
# What a prompt costs is the processes it starts, so this one starts one
# per Enter in a repo and none outside:
#
#   * ONE `git status --porcelain=v2 --branch` yields branch, staged,
#     unstaged, untracked, ahead, behind and the commit sha together.
#   * PS1 reads VARIABLES (__PS1_GIT, __PS1_CONDA) that PROMPT_COMMAND
#     sets. A `$(...)` in PS1 forks on every single Enter.
#   * The right side's visible width is accumulated as the string is
#     built, so nothing shells out to strip color or to count
#     double-width emoji afterwards.
#   * The GitHub cache is read with the `read` builtin and timestamped
#     from $EPOCHSECONDS, so displaying it costs no processes at all.
#
# Keep it that way. Anything you add below runs on every prompt, and CI
# counts the processes.

# ─── Conda ──────────────────────────────────────────────────────────
# Conda would put its own (env) in front of PS1; this file draws it.
export CONDA_CHANGEPS1=false

# ─── Colors and icons: the settings ────────────────────────────────
# The public interface of this file. Set any of these BEFORE sourcing it;
# they are read once, here, so changing one later needs a re-source.
#
#   PS1_COLOR_<NAME>   a 256-color number (0-255) or a hex color (#rrggbb)
#   PS1_ICON_<NAME>    any string; empty hides that marker
#   PS1_ICON_<NAME>_W  the columns it occupies, when the guess below is wrong
#
# Everything else in this file -- every __name -- is internal and may change.
#
# It runs in your shell, with your options. Under `set -u` an unset
# variable is an error on every Enter, so anything that may be unset is
# read as ${name-}.
#
# Colors become real ESC bytes rather than the string "\033": building the
# prompt from actual control characters means `printf '%s'` is enough,
# where `printf '%b'` would also expand any backslash in the data printed.
#
# A value that is neither form warns once on stderr and keeps the default,
# which may itself be either form. 10# because a leading zero would
# otherwise read as octal and `08` would be an error.
__ps1_color() {  # <out var> <NAME> <default: 0-255 or #rrggbb> [bold]
  local n="PS1_COLOR_$2" v sgr=""
  for v in "${!n:-$3}" "$3"; do
    if [[ "$v" =~ ^[0-9]{1,3}$ ]] && (( 10#$v < 256 )); then
      sgr="38;5;$((10#$v))"; break
    elif [[ "$v" =~ ^#?([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$ ]]; then
      sgr="38;2;$((16#${BASH_REMATCH[1]}));$((16#${BASH_REMATCH[2]}));$((16#${BASH_REMATCH[3]}))"; break
    fi
    printf 'ps1: %s=%q is not 0-255 or #rrggbb; using %s\n' "$n" "$v" "$3" >&2
  done
  printf -v "$1" '\033[%s%sm' "${4:+1;}" "$sgr"
}

# Width matters only for icons on the right side and for the fitting pass,
# which add up visible columns as they build the line. bash cannot ask the
# terminal how wide a glyph is, so: an explicit _W wins; plain ASCII is its
# length; anything else is assumed to be one double-width glyph, which is
# what the default emoji are. A Nerd Font or Material icon is usually ONE
# column -- set its _W.
__ps1_icon() {  # <out var> <width out var> <NAME> <default>
  local n="PS1_ICON_$3" wn="PS1_ICON_$3_W" v w chars
  v="${!n-$4}"   # - and not :-, so that set-but-empty hides the marker
  w="${!wn:-}"
  printf -v "$1" '%s' "$v"
  if [[ ! "$w" =~ ^[0-9]+$ ]]; then
    # ASCII when its length in characters equals its length in bytes;
    # the local LC_ALL makes ${#v} count bytes and is undone on return.
    chars=${#v}
    local LC_ALL=C
    if (( chars == ${#v} )); then w=$chars; else w=2; fi
  fi
  printf -v "$2" '%s' "$w"
}

__ps1_color __C_HOST      HOST      75
__ps1_color __C_PATH      PATH      110
__ps1_color __C_CONDA     CONDA     141
__ps1_color __C_BRANCH    BRANCH    215
__ps1_color __C_STAGED    STAGED    150
__ps1_color __C_UNSTAGED  UNSTAGED  203
# The quietest of the three dirty-state colors: untracked is the least
# urgent of them.
__ps1_color __C_UNTRACKED UNTRACKED 180
__ps1_color __C_GH        CI        250
__ps1_color __C_WARN      WARN      214
# The unstaged red, but bold: a predicted conflict is the loudest thing on
# the line.
__ps1_color __C_CONFLICT  CONFLICT  203 bold
# A pull request's number, in the color of its review state. Pending is the
# yellow Claude Code draws its own PR badge and "auto mode on" in.
__ps1_color __C_PR_PENDING  PR_PENDING  '#ffc107'
__ps1_color __C_PR_APPROVED PR_APPROVED 150
__ps1_color __C_PR_CHANGES  PR_CHANGES  203
__ps1_color __C_PR_DRAFT    PR_DRAFT    242
__C_OFF=$'\033[0m'

# 🌎 and 🔒 are East Asian Wide; 🛡 is Neutral and needs the U+FE0F
# variation selector to render as an emoji at all, so terminals draw it 2
# columns wide while wcwidth() calls it 1. That mismatch is harmless for
# the three left-side markers: they sit on the first line of a two-line
# PS1, and readline measures only the text after the last newline when it
# places the cursor. Moving any of them below the \n would make the width
# lie matter — see the __NP_ON comment below for that class of bug.
__ps1_icon __I_PUBLIC    __IW_PUBLIC    PUBLIC    "🌎"
__ps1_icon __I_PRIVATE   __IW_PRIVATE   PRIVATE   "🔒"
__ps1_icon __I_PROTECTED __IW_PROTECTED PROTECTED "🛡️"
__ps1_icon __I_AHEAD     __IW_AHEAD     AHEAD     "🔼"
__ps1_icon __I_BEHIND    __IW_BEHIND    BEHIND    "🔽"
__ps1_icon __I_CI_PASS   __IW_CI_PASS   CI_PASS   "✅"
__ps1_icon __I_CI_FAIL   __IW_CI_FAIL   CI_FAIL   "❌"
__ps1_icon __I_CI_RUN    __IW_CI_RUN    CI_RUN    "⏳"
# What goes before a pull request's number; empty hides the number.
__ps1_icon __I_PR        __IW_PR        PR        "#"
unset -f __ps1_color __ps1_icon

# \001 and \002 are what bash's \[ and \] decode to: "readline, the bytes
# between these occupy no columns". They cannot be spelled \[ and \] in
# __PS1_GIT / __PS1_CONDA, because bash decodes backslash escapes in PS1
# *before* it expands the variables — a \[ arriving through a variable
# stays literal, readline counts the color bytes as visible, and long
# command lines and Ctrl-R recall wrap in the wrong place.
__NP_ON=$'\001'
__NP_OFF=$'\002'

# ─── Time helpers ───────────────────────────────────────────────────

# __relative_age <out_var> <epoch> <now_epoch>
# Formats an age as now / 2m / 1h / 3d / 2w into a variable, in pure bash:
# no `date`, no fork.
#
# The local is __ra_secs, not the obvious `age`, because bash locals are
# dynamically scoped: a caller doing `__relative_age age ...` would have
# `printf -v age` land on THIS function's local and vanish on return. The
# prefix is what makes the out-parameter safe to name anything.
__relative_age() {
  local __ra_secs=$(( $3 - $2 ))
  if   (( __ra_secs < 60 ));     then printf -v "$1" "now"
  elif (( __ra_secs < 3600 ));   then printf -v "$1" "%dm" $(( __ra_secs / 60 ))
  elif (( __ra_secs < 86400 ));  then printf -v "$1" "%dh" $(( __ra_secs / 3600 ))
  elif (( __ra_secs < 604800 )); then printf -v "$1" "%dd" $(( __ra_secs / 86400 ))
  else                                printf -v "$1" "%dw" $(( __ra_secs / 604800 ))
  fi
}

# ─── Background cache ───────────────────────────────────────────────
#
# Three segments below want an answer too slow to compute on the prompt
# path: CI status (a network round trip), repo visibility and branch
# protection (two more), and whether a diverged pull would conflict (a
# merge). All three want the same shape — show what was last known
# instantly, refresh in a detached job — so the shape lives here once.
#
# The contract: a producer is called as `<fn> [args...]` and PRINTS one
# line of |-separated fields, or nothing when it has no answer. Those
# fields are its own business. This layer owns everything else: it appends
# the epoch the entry EXPIRES at as the last field, writes the line
# atomically, and strips that field again on the way back out — so a
# producer that had no answer simply reads back as no fields at all.
#
# An expiry rather than a fetch time, so that "no answer" can be cached
# too, for less long, without a sentinel the reader has to know about.
# Caching it is the point: uncached, a GitHub repo with no workflows, a
# commit not pushed yet, a GitLab remote or a logged-out gh each cost a gh
# launch, and an API call, on every Enter.

__CACHE_PENDING_TTL=120  # seconds before an unfinished refresh is presumed dead
__CACHE_MISS_TTL=60      # seconds before "no answer" is asked again

# Key -> file name, filled in once per key per shell. See __cache_name.
# -g so that sourcing this file from inside a function still makes it global.
declare -gA __CACHE_NAMES=()

# __cache_name <key>
# Records in __CACHE_NAMES the file name the entry for <key> lives under:
# the key itself, or a hash of it when it is too long to be one.
#
# Keys carry the repo's full path, and a file name is at most 255 BYTES.
# A longer one could write neither its entry nor its pending marker, and
# every Enter would launch another refresh. 200, not 255, because the
# marker and the temporary file add suffixes. The hash is FNV-1a, in bash
# so it costs no fork; it is slow there, which is why each key pays it
# once and is remembered.
__cache_name() {
  local LC_ALL=C k="$1" i c h=0xcbf29ce484222325
  if (( ${#k} <= 200 )); then
    __CACHE_NAMES[$1]="$1"
    return
  fi
  for (( i = 0; i < ${#k}; i++ )); do
    printf -v c '%d' "'${k:i:1}"
    (( h = (h ^ (c & 255)) * 0x100000001b3 ))
  done
  # The key's tail stays readable, for whoever is looking in the directory.
  printf -v c '%016x' "$h"
  __CACHE_NAMES[$1]="h${c}_${k: -40}"
}

# __cache_run <cache_file> <ttl> <fn> [args...]
# The detached half. Forks as freely as it likes — by the time this runs
# it is already off the prompt path.
__cache_run() {
  local cache_file="$1" ttl="$2" fn="$3" line
  shift 3

  line=$("$fn" "$@")
  line="${line%%$'\n'*}"
  # No answer is kept for less long, so a fresh login or a first push
  # shows up within a minute rather than within the TTL.
  [[ -z "$line" ]] && (( ttl > __CACHE_MISS_TTL )) && ttl=$__CACHE_MISS_TTL

  __cache_write "$cache_file" "$line" "$ttl"

  # These caches are keyed, so they accumulate an entry per commit, per
  # branch, per merge. Sweeping here costs nothing; sweeping in the prompt
  # would cost a `find`. -mtime +1 rounds down, so it really means "two
  # days or older" — this is garbage collection, not a TTL, and the TTL is
  # what keeps answers fresh.
  find "${cache_file%/*}" -type f -mtime +1 -delete 2>/dev/null

  rm -f "${cache_file}.pending"
}

# __cache_write <file> <fields> <ttl>
# Writes one entry: the fields, then the epoch it expires at. Written
# beside the entry and renamed over it: a prompt reading at the same moment
# as a plain `>` would find the file truncated and empty, where rename is
# atomic, so it finds the old line or the new one.
__cache_write() {
  local tmp="$1.$BASHPID.tmp"
  printf '%s%s\n' "${2:+$2|}" "$(( EPOCHSECONDS + $3 ))" > "$tmp" && mv -f "$tmp" "$1" \
    || rm -f "$tmp"
}

# __cache_read <file>
# Sets __CACHE_FIELDS to the entry's fields, empty when there is no entry
# or it recorded no answer, and __CACHE_EXPIRES to the epoch it expires at
# (0 when there is none). The one reader of the format __cache_write
# writes. Spends no processes: `read` is a builtin.
__cache_read() {
  # Split straight out of the file. Reading the line and splitting it
  # afterwards would want a <<< here-string, and bash implements those
  # with a pipe or a temporary file — real I/O, on the prompt path, per
  # segment.
  __CACHE_FIELDS=() __CACHE_EXPIRES=0
  [[ -f "$1" ]] && IFS='|' read -r -a __CACHE_FIELDS < "$1"

  # The expiry is the layer's own field; what is left is the producer's.
  # (Guarded: [-1] of an empty array is an error message, not an empty string.)
  (( ${#__CACHE_FIELDS[@]} )) || return 0
  __CACHE_EXPIRES="${__CACHE_FIELDS[-1]}"
  unset '__CACHE_FIELDS[-1]'
  # A leading zero too: `(( ))` reads 08 as octal, and prints an error.
  case "$__CACHE_EXPIRES" in
    '' | *[!0-9]* | 0?*) __CACHE_EXPIRES=0 ;;
  esac
  return 0
}

# __cache_get <dir> <ttl> <key> <now> <fn> [args...]
# Sets __CACHE_FIELDS to the producer's fields for this key, empty when
# there is none yet or it had no answer, and __CACHE_EXPIRES to the epoch
# the entry expires at (0 when there is none). Launches <fn> detached when
# the entry has expired. Spends no processes: the read is a builtin and
# the expiry is arithmetic.
#
# The locals carry a __cg_ prefix, and __CACHE_FIELDS is a global, for the
# reason __relative_age gives: bash locals are dynamically scoped, and a
# plainly-named one here would shadow the caller's variable of that name.
__cache_get() {
  local __cg_dir="$1" __cg_ttl="$2" __cg_key="$3" __cg_now="$4" __cg_fn="$5"
  shift 5

  [[ -n "${__CACHE_NAMES[$__cg_key]-}" ]] || __cache_name "$__cg_key"
  local __cg_file="${__cg_dir}/${__CACHE_NAMES[$__cg_key]}"
  local __cg_pending="${__cg_file}.pending"

  __cache_read "$__cg_file"
  (( __cg_now > __CACHE_EXPIRES )) || return 0

  # A pending marker whose job died — terminal closed, SIGKILL — is removed
  # by nobody, and would freeze its entry for good. A trap cannot fix that
  # (SIGKILL runs no traps), so the marker carries the epoch it was written
  # at and anything too old is a corpse. Unreadable or empty counts as too
  # old: the worst case there is a duplicate refresh, where the worst case
  # of trusting it is freezing forever.
  local __cg_pend=""
  [[ -f "$__cg_pending" ]] && read -r __cg_pend < "$__cg_pending"
  case "$__cg_pend" in
    '' | *[!0-9]* | 0?*) __cg_pend=0 ;;
  esac
  (( __cg_now - __cg_pend > __CACHE_PENDING_TTL )) || return 0

  # The directory is made here, the first time a refresh is due, rather
  # than at source time, where it would fork in every shell that starts.
  # It has to exist before the marker below. umask, not `mkdir -m`: -m
  # applies to the last directory only.
  [[ -d "$__cg_dir" ]] || (umask 077 && mkdir -p "$__cg_dir") 2>/dev/null

  # 2>/dev/null FIRST: the directory can still be unwritable, redirections
  # are applied left to right, and the other order leaks the failure to the
  # terminal mid-prompt.
  #
  # No marker, no refresh. Where the marker cannot be written the answer
  # cannot be either (another user's XDG_RUNTIME_DIR after `su`, a full
  # tmpfs, a read-only home), and a refresh would start on every Enter.
  printf '%s' "$__cg_now" 2>/dev/null > "$__cg_pending" || return 0

  # Launched from inside a subshell, not as a bare `... & disown`. An
  # interactive shell announces a background job as "[1] 12345" on stderr,
  # and this runs in the shell itself rather than inside a $( ), so the
  # announcement would land in the terminal every time a cache went stale.
  # Job control is off in a subshell, which silences it; the grandchild
  # outlives the subshell and is reparented, so no disown is needed.
  # Its output goes nowhere: it would otherwise still own the terminal, and
  # anything it printed would land in the middle of whatever you typed.
  ( __cache_run "$__cg_file" "$__cg_ttl" "$__cg_fn" "$@" >/dev/null 2>&1 & )
  return 0
}

# ─── Where the caches live ──────────────────────────────────────────
# Per user, never a fixed name in /tmp. A shared /tmp lets any other
# account create /tmp/gh_status_cache first and fill it: this prompt would
# then print their bytes -- terminal escapes included -- into yours, and
# feed their fields to its arithmetic. XDG_RUNTIME_DIR is the user's own
# 0700 tmpfs on systemd machines, cleared at logout like /tmp; the cache
# directory is the fallback where there is none.
__PS1_CACHE_ROOT="${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-${HOME-}/.cache}}/ps1"

# ─── GitHub Actions (on by default; export GH_PROMPT=0 to hide) ─────
#
# Only displays for repos that HAVE workflows.
# Background refresh every 60s — never blocks prompt.
# Timestamp = when the workflow actually ran (not cache age).
export GH_PROMPT="${GH_PROMPT:-1}"

__GH_CACHE_DIR="$__PS1_CACHE_ROOT/gh_status"
__GH_TTL=60           # seconds before a cached answer is refreshed

# Cache file: succeeded|total|symbol|run_epoch|skipped|expires_epoch
#
# Both timestamps are integers rather than ISO strings, and the expiry
# lives in the file rather than in its mtime. That is what lets the
# display path below run without a single `date` or `stat`.
#
# The key is the worktree and the commit sha, not $PWD. Check runs belong
# to a commit, so every subdirectory of a repo shares one entry instead of
# each making its own API call, and a new commit never shows the previous
# one's verdict. The worktree is in it because a fork and its parent can
# sit at the same sha with different CI.

# __gh_remote <branch>
# Sets __gh_host and __gh_repo (OWNER/REPO) for the GitHub repo this
# branch belongs to: the remote it tracks, else origin, else the first
# remote. Fails for a remote that is not a URL, or on a host other than
# github.com that gh holds no login for. Runs only in the detached
# refresh, so it forks freely.
#
# A branch can track a URL instead of a remote: `gh pr checkout` writes a
# fork's URL there. That is no remote, so origin answers, and on purpose:
# a pull request's check runs are on the repo it was opened against, and
# the fork has none.
#
# Not a bare `gh repo view`. That makes gh pick a remote by its OWN
# ranking, where a remote named `upstream` outranks origin — so in a fork
# it answers for the parent repo, and the globe, the shield and the CI
# block would all describe a repo you are not on.
#
# `gh auth token` is a local lookup: a host with no login (gitlab.com, an
# intranet git server) is turned away before anything touches the network.
# Not asked for github.com, where a logged-out `gh api` already fails the
# same way without the network — and asking would start one more gh.
__gh_remote() {
  local branch="$1" remote="" url host path
  __gh_host="" __gh_repo=""

  [[ -n "$branch" ]] && remote=$(git config "branch.${branch}.remote" 2>/dev/null)
  # `.` means it tracks another LOCAL branch — there is no remote in that.
  [[ -z "$remote" || "$remote" == . ]] && remote=origin
  url=$(git remote get-url "$remote" 2>/dev/null) \
    || url=$(git remote get-url origin 2>/dev/null) \
    || url=$(git remote get-url "$(git remote 2>/dev/null | head -n 1)" 2>/dev/null) \
    || return 1

  # scheme://[user@]host[:port]/owner/repo[.git]   or   [user@]host:owner/repo[.git]
  case "$url" in
    *://*) url="${url#*://}"; host="${url%%/*}"; path="${url#*/}"
           host="${host##*@}"; host="${host%%:*}" ;;
    *:*)   host="${url%%:*}"; path="${url#*:}"; host="${host##*@}" ;;
    *)     return 1 ;;  # a path on disk
  esac
  path="${path%/}"; path="${path%.git}"
  # git@github.com:/owner/repo is the same repo to git, and a 404 to the API.
  while [[ "$path" == /* ]]; do path="${path#/}"; done
  # GitHub's ssh-over-443 endpoint is github.com under another name.
  [[ "$host" == ssh.github.com ]] && host=github.com
  [[ -n "$host" && "$path" == */* ]] || return 1

  [[ "$host" == github.com ]] || gh auth token --hostname "$host" &>/dev/null || return 1
  __gh_host="$host" __gh_repo="$path"
}

# __uri_encode <string>
# Prints it percent-encoded, keeping only unreserved characters and `/`.
# A branch goes into an API path, and `fix#12` sent raw is `fix` — the
# `#` starts a URL fragment — so a branch named `main#x` would borrow
# main's protection. Bytes, not characters: hence the C locale.
__uri_encode() {
  local LC_ALL=C s="$1" c i out=""
  for (( i = 0; i < ${#s}; i++ )); do
    c="${s:i:1}"
    case "$c" in
      [A-Za-z0-9._~/-]) out+="$c" ;;
      *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
    esac
  done
  printf '%s' "$out"
}

# __gh_refresh <sha> <branch>
# A producer for __cache_get: prints the fields, or nothing.
#
# One jq pass over every page (`--paginate`: a page holds at most 100
# runs). A finished run counts as failed unless it succeeded, was skipped
# or was neutral, so timed_out, cancelled, startup_failure and
# action_required are all failures. The age is the most recent run's, not
# whichever the API happened to list first, and jq converts it, so no
# `date` is spent.
__gh_refresh() {
  local sha="$1" branch="$2" result
  __gh_remote "$branch" || return 0
  result=$(gh api --hostname "$__gh_host" --paginate \
             "repos/${__gh_repo}/commits/${sha}/check-runs?per_page=100" 2>/dev/null) || return 0

  jq -rs '
    [ .[].check_runs[] ] as $r
    | select($r | length > 0)
    | [ ($r | map(select(.conclusion == "success")) | length),
        ($r | length),
        ( if any($r[]; .status == "completed"
                       and (.conclusion | IN("success", "skipped", "neutral") | not))
            then "fail"
          elif any($r[]; .status != "completed") then "run"
          else "ok" end ),
        ( $r | map(.completed_at // .started_at // empty) | max
          | if . == null then "" else (try fromdateiso8601 catch "") end ),
        ($r | map(select(.conclusion == "skipped")) | length)
      ] | map(tostring) | join("|")' <<< "$result" 2>/dev/null
}

# Both GitHub segments remember what they read, in the shell, until the
# entry it came from expires. Until then the file cannot have changed —
# only a refresh rewrites it, and a refresh is only launched once the
# entry has expired. An entry still being fetched has no expiry yet, so
# the next prompt reads the file again and picks the answer up the moment
# it lands. The memo key is the worktree plus the branch or sha, joined by
# \001, which cannot occur in a ref name.

# __gh_segment <sha> <branch> <now_epoch>
# Sets __gh_out (the rendered segment) and __gh_w (its width in columns).
# Spends no processes: `read` is a builtin and the age is arithmetic.
# Only the background refresh it may launch costs anything.
# The branch only says which remote to ask; it is not part of the key.
__gh_segment() {
  __gh_out=""
  __gh_w=0

  [[ "${GH_PROMPT-}" == "1" ]] || return
  local sha="$1" branch="$2" now="$3"
  [[ -n "$sha" ]] || return
  (( __HAS_GH && __HAS_JQ )) || return

  # Everything but the age is remembered: the age is relative to now, and
  # remembering it would freeze "4m" for up to a minute.
  local memo="$__GIT_TOPLEVEL"$'\001'"$sha"
  if [[ "$memo" != "${__GS_MEMO-}" ]] || (( now > __GS_EXPIRES )); then
    __gh_read "$sha" "$branch" "$now"
    __GS_MEMO="$memo" __GS_EXPIRES=$__CACHE_EXPIRES
  fi
  [[ -n "$__GS_HEAD" ]] || return

  local age=""
  [[ -n "$__GS_RUN" ]] && __relative_age age "$__GS_RUN" "$now"

  __gh_out="${__C_GH}[${__GS_HEAD} ${age}]${__C_OFF}"
  # Visible: [ head <space> age ] — the brackets and the space are 3.
  __gh_w=$(( __GS_HEAD_W + ${#age} + 3 ))
}

# __gh_read <sha> <branch> <now_epoch>
# The part of __gh_segment that is remembered: reads the entry and sets
# __GS_HEAD, the segment's text up to its age ("5/5 ✅ (1 skipped)"),
# empty when there is nothing to show; __GS_HEAD_W, its width; and
# __GS_RUN, the run's epoch or empty.
__gh_read() {
  local sha="$1" branch="$2" now="$3"
  __GS_HEAD="" __GS_HEAD_W=0 __GS_RUN=""

  local key="${__GIT_TOPLEVEL//\//%}#${sha}"
  __cache_get "$__GH_CACHE_DIR" "$__GH_TTL" "$key" "$now" __gh_refresh "$sha" "$branch"

  local s="${__CACHE_FIELDS[0]-}" t="${__CACHE_FIELDS[1]-}" sym="${__CACHE_FIELDS[2]-}"
  local run_epoch="${__CACHE_FIELDS[3]-}" skipped="${__CACHE_FIELDS[4]-}"

  [[ -n "$s" && -n "$t" ]] || return 0

  # Both of these reach `(( ))` below, and a damaged entry need not have
  # the shape this expects. A non-number fed to the arithmetic prints
  #
  #   value too great for base (error token is "08")
  #
  # into the middle of the prompt, once per Enter, until the entry is
  # rewritten. Anything non-numeric is treated as absent, and so is a
  # number with a leading zero, which is all digits and still that error.
  case "$run_epoch" in
    *[!0-9]* | 0?*) run_epoch="" ;;
  esac
  case "$skipped" in
    '' | *[!0-9]* | 0?*) skipped=0 ;;
  esac

  local emoji emoji_w
  case "$sym" in
    fail) emoji="$__I_CI_FAIL" emoji_w=$__IW_CI_FAIL ;;
    run)  emoji="$__I_CI_RUN"  emoji_w=$__IW_CI_RUN ;;
    *)    emoji="$__I_CI_PASS" emoji_w=$__IW_CI_PASS ;;
  esac

  local skipped_str=""
  (( skipped > 0 )) && skipped_str=" (${skipped} skipped)"

  __GS_HEAD="${s}/${t} ${emoji}${skipped_str}"
  # Visible: s / t <space> icon <skipped> — the slash and the space are 2.
  __GS_HEAD_W=$(( ${#s} + ${#t} + 2 + emoji_w + ${#skipped_str} ))
  __GS_RUN="$run_epoch"
  return 0
}

# ─── Repo visibility and branch protection ──────────────────────────
#
# Wrapped around the branch on the left side of the prompt:
#
#   🌎 main 🛡️     public repo, branch has protection rules
#   🔒 main        private repo, no rules on this branch
#
# Both answers live on GitHub, so both are fetched exactly the way CI
# status above is: a detached job writes a cache file, and the prompt
# reads it back with the `read` builtin. A repo you have not visited in
# the last __GH_REPO_TTL seconds therefore shows its branch bare for one
# prompt and decorated from the next one.
#
# Cache file: visibility|protected|expires_epoch
#
# Keyed on worktree + branch, NOT on the commit sha the CI cache uses.
# Neither answer is a property of a commit — protection attaches to a
# branch NAME and visibility to the repo — so a new commit must not throw
# the answer away. The worktree is in the key because two worktrees of
# one repo can sit on different branches, and a submodule's visibility is
# its own.
__GH_REPO_CACHE_DIR="$__PS1_CACHE_ROOT/gh_repo"
__GH_REPO_TTL=300      # visibility and protection rules both change rarely

# __repo_meta_refresh <branch>
# A producer for __cache_get: prints the fields, or nothing. No visibility
# means no GitHub repo here — a non-GitHub remote, a deleted repo, an
# expired token — and printing nothing records that as a miss.
#
# Every call is checked for success, not just for output: on an error gh
# prints the error BODY to stdout, and a 404 would go into the cache as
# this repo's "visibility".
__repo_meta_refresh() {
  local branch="$1" vis prot=0 out enc

  __gh_remote "$branch" || return 0

  # Visibility belongs to the repo, protection to a branch, so visibility
  # is kept in an entry of its own, keyed by the GitHub repo: every branch,
  # worktree and clone of it shares one call per __GH_REPO_TTL. Read and
  # written here, in the background, so the prompt still reads one entry
  # per segment.
  local vfile="$__GH_REPO_CACHE_DIR/visibility#${__gh_host}%${__gh_repo//\//%}" fetched=0
  __cache_read "$vfile"
  vis="${__CACHE_FIELDS[0]-}"
  if (( EPOCHSECONDS > __CACHE_EXPIRES )); then
    vis=$(gh api --hostname "$__gh_host" "repos/${__gh_repo}" -q .visibility 2>/dev/null) || return 0
    fetched=1
  fi
  case "$vis" in
    public | private | internal) ;;
    *) return 0 ;;
  esac
  (( fetched )) && __cache_write "$vfile" "$vis" "$__GH_REPO_TTL"

  if [[ -n "$branch" ]]; then
    enc=$(__uri_encode "$branch")
    # The branch's own `.protected` first: it covers classic protection
    # AND rulesets, so on a pushed branch it is the whole answer in one
    # call. It 404s on a branch that exists only here, and for those the
    # rulesets endpoint answers instead: it needs no admin rights, and a
    # ruleset matches a NAME rather than an existing ref.
    #
    # Only a 404 falls back. The rulesets endpoint cannot see classic
    # protection, so falling back on a rate limit or a 5xx would cache
    # "unprotected" for a classically protected branch. Any other failure
    # is no answer at all, retried within a minute. The 404 is read off
    # the body, which gh prints to stdout even on error.
    if out=$(gh api --hostname "$__gh_host" "repos/${__gh_repo}/branches/${enc}" -q '.protected' 2>/dev/null); then
      [[ "$out" == true ]] && prot=1
    elif [[ "$out" == *'"status":"404"'* ]] \
      && out=$(gh api --hostname "$__gh_host" "repos/${__gh_repo}/rules/branches/${enc}" -q 'length' 2>/dev/null); then
      [[ "$out" =~ ^[0-9]+$ ]] && (( out > 0 )) && prot=1
    else
      return 0
    fi
  fi

  printf '%s|%s' "$vis" "$prot"
}

# __repo_meta_segment <branch> <now_epoch>
# Sets __repo_pre (rendered left of the branch) and __repo_post (right of
# it). An empty branch still gets visibility — that is the detached-HEAD
# call, where there is no branch name for a rule to attach to.
# Spends no processes; only the background refresh it may launch does.
__repo_meta_segment() {
  local branch="$1" now="$2"
  # Forgetting as well as clearing: switched back on, it reads afresh.
  if [[ "${GH_PROMPT-}" != "1" ]] || (( ! __HAS_GH )); then
    __repo_pre="" __repo_post="" __repo_pre_w=0 __repo_post_w=0 __RM_MEMO=""
    __repo_pr="" __repo_pr_w=0
    return 0
  fi

  # Nothing here depends on the clock, so the whole result is remembered,
  # and the six outputs are themselves the memory: nothing else writes
  # them, so a hit leaves them exactly as the last call set them.
  local memo="$__GIT_TOPLEVEL"$'\001'"$branch"
  [[ "$memo" == "${__RM_MEMO-}" ]] && (( now <= __RM_EXPIRES )) && return 0
  __repo_pre="" __repo_post="" __repo_pre_w=0 __repo_post_w=0

  # Slashes become % so that a path and a branch like feature/foo compose
  # into one file name; __cache_get shortens one that is too long.
  local key="${__GIT_TOPLEVEL//\//%}#${branch//\//%}"

  __cache_get "$__GH_REPO_CACHE_DIR" "$__GH_REPO_TTL" "$key" "$now" \
    __repo_meta_refresh "$branch"

  local vis="${__CACHE_FIELDS[0]-}" prot="${__CACHE_FIELDS[1]-}"

  # Internal is an org repo visible to that org and nobody else. It is not
  # public, so it reads as the lock rather than inventing a third glyph.
  case "$vis" in
    public)
      [[ -n "$__I_PUBLIC" ]] && { __repo_pre="$__I_PUBLIC "; __repo_pre_w=$(( __IW_PUBLIC + 1 )); } ;;
    private | internal)
      [[ -n "$__I_PRIVATE" ]] && { __repo_pre="$__I_PRIVATE "; __repo_pre_w=$(( __IW_PRIVATE + 1 )); } ;;
  esac
  [[ "$prot" == "1" && -n "$__I_PROTECTED" ]] \
    && { __repo_post=" $__I_PROTECTED"; __repo_post_w=$(( __IW_PROTECTED + 1 )); }
  __RM_MEMO="$memo" __RM_EXPIRES=$__CACHE_EXPIRES

  # The pull request (below) has an entry of its own, which keeps a minute
  # rather than five, and is remembered with the rest until the first of
  # the two expires. Here rather than in a segment of its own because a
  # function call per Enter, even one that returns at once, measured ~20µs.
  __repo_pr="" __repo_pr_w=0
  if [[ -n "$branch" && -n "$__I_PR" ]]; then
    __cache_get "$__GH_PR_CACHE_DIR" "$__GH_PR_TTL" "$key" "$now" __pr_refresh "$branch"
    (( __CACHE_EXPIRES < __RM_EXPIRES )) && __RM_EXPIRES=$__CACHE_EXPIRES
    __pr_render "${__CACHE_FIELDS[0]-}" "${__CACHE_FIELDS[1]-}" "${__CACHE_FIELDS[2]-}"
  fi
  return 0
}

# ─── The branch's pull request ──────────────────────────────────────
#
# After the branch and its shield, the open pull request it is the head
# of, as a link (OSC 8: Ctrl+click opens it in WezTerm, Kitty, iTerm2 and
# others; a terminal without links shows the plain number):
#
#   🌎 topic #217
#
# In the color of its review state: pending, approved, changes requested,
# draft. Fetched like the markers around it, but kept for a minute rather
# than five, because a pull request is opened right after a push and
# should not take five minutes to appear.
#
# Cache file: number|state|url|expires_epoch
#
# Keyed on worktree + branch, like the markers: a pull request belongs to
# a branch name, not a commit.
__GH_PR_CACHE_DIR="$__PS1_CACHE_ROOT/gh_pr"
__GH_PR_TTL=60

# __pr_refresh <branch>
# A producer for __cache_get: prints the fields, or nothing when there is
# no open pull request or no answer.
#
# Asked of the repo __gh_remote names, the one the markers describe. The
# head is the branch's own: the name it pushes to (branch.*.merge) on the
# owner of the remote or URL it tracks. That is what makes a fork's pull
# request checked out with `gh pr checkout` show, and what keeps a fork's
# pull request from ITS main off yours.
__pr_refresh() {
  local branch="$1" remote url owner head out
  [[ -n "$branch" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  __gh_remote "$branch" || return 0

  owner="${__gh_repo%%/*}"
  remote=$(git config "branch.${branch}.remote" 2>/dev/null)
  case "$remote" in
    '' | .) ;;
    *) if [[ "$remote" == *[:/]* ]]; then url="$remote"
       else url=$(git remote get-url "$remote" 2>/dev/null); fi
       url="${url%/}"; url="${url%.git}"; url="${url%/*}"; url="${url##*[/:]}"
       [[ -n "$url" ]] && owner="$url" ;;
  esac
  head=$(git config "branch.${branch}.merge" 2>/dev/null)
  head="${head#refs/heads/}"
  [[ -n "$head" && "$head" != refs/* ]] || head="$branch"

  out=$(gh pr list --repo "${__gh_host}/${__gh_repo}" --head "$head" --state open --limit 20 \
          --json number,url,isDraft,reviewDecision,headRepositoryOwner 2>/dev/null) || return 0
  jq -r --arg o "$owner" '
    [ .[] | select((.headRepositoryOwner.login // "" | ascii_downcase) == ($o | ascii_downcase)) ][0]
    | select(. != null)
    | [ (.number | tostring),
        ( if .isDraft then "draft"
          elif .reviewDecision == "APPROVED" then "approved"
          elif .reviewDecision == "CHANGES_REQUESTED" then "changes_requested"
          else "pending" end ),
        .url ] | join("|")' <<< "$out" 2>/dev/null
}

# __pr_render <number> <state> <url>
# Sets __repo_pr (rendered after the shield, with its leading space) and
# __repo_pr_w (its width in columns) from a cache entry's fields. Called
# by __repo_meta_segment only when its memory misses.
__pr_render() {
  local num="$1" state="$2" url="$3" c
  [[ "$num" =~ ^[0-9]+$ ]] || return 0
  case "$state" in
    approved)          c="$__C_PR_APPROVED" ;;
    changes_requested) c="$__C_PR_CHANGES" ;;
    draft)             c="$__C_PR_DRAFT" ;;
    *)                 c="$__C_PR_PENDING" ;;
  esac
  # The link's bytes are invisible, so they go inside \001..\002 with the
  # color; only the number is counted. A URL with a control character or a
  # space in it is left out rather than written into the terminal. A class,
  # not a range like [!-~]: in a UTF-8 locale a range follows collation
  # order and matched nothing.
  local open="" close=""
  if [[ "$url" =~ ^https://[[:graph:]]+$ ]]; then
    open=$'\033]8;;'"$url"$'\033\\' close=$'\033]8;;\033\\'
  fi
  __repo_pr=" ${__NP_ON}${c}${open}${__NP_OFF}${__I_PR}${num}${__NP_ON}${close}${__C_OFF}${__NP_OFF}"
  __repo_pr_w=$(( 1 + __IW_PR + ${#num} ))
  return 0
}

# ─── Will the pull fight you? ───────────────────────────────────────
#
# 🔼2 🔽3 says the pull is not a fast-forward. It does not say whether
# merging those commits will conflict. `git merge-tree` answers exactly
# that: it performs the merge in memory and reports the result, touching
# no working tree, no index and no branch.
#
#   exit 0                  merges clean
#   exit 1 + stdout         conflicts; stdout is the tree oid then paths
#   exit 1 + NO stdout      the ref does not exist
#   exit 128 / 129          unrelated histories, or a git too old for
#                           --write-tree (added in 2.38)
#
# That third line is the trap. A missing upstream ref exits 1 exactly
# like a real conflict does, so the obvious `if ! git merge-tree ...`
# reports a conflict that does not exist every time the ref is gone. The
# tree oid on stdout is what tells them apart, and it is why this reads
# the output rather than trusting the status alone. Exit 129 is also why
# no version check is needed: an old git simply lands in the "unknown"
# case and the prompt stays quiet.
#
# ONLY RUN WHEN DIVERGED. Behind-but-not-ahead fast-forwards, and a
# fast-forward cannot conflict, so the common case never starts this at
# all. And in the background even then: the merge takes as long as the
# two histories make it, and a prompt does not get a worst case like that.
#
# Cache file: conflicted_files|expires_epoch
__GIT_MERGE_CACHE_DIR="$__PS1_CACHE_ROOT/git_merge"
__GIT_MERGE_TTL=300

# __merge_refresh <upstream>
# A producer for __cache_get: prints the conflicted file count, or nothing.
__merge_refresh() {
  local upstream="$1"
  local out rc files=0 line

  out=$(git --no-optional-locks merge-tree --write-tree --name-only \
          HEAD "$upstream" 2>/dev/null)
  rc=$?

  if (( rc == 1 )) && [[ -n "$out" ]]; then
    # Line 1 is the merged tree's oid. The conflicted paths follow it, and
    # a blank line ends them before git's human-readable explanation.
    {
      read -r line
      while IFS= read -r line && [[ -n "$line" ]]; do (( ++files )); done
    } <<< "$out"
  elif (( rc != 0 )); then
    # Unknown, not clean. Print nothing rather than a reassuring zero —
    # silence here already means "merges fine", and this is the one
    # indicator where guessing wrong in that direction is the bad way.
    return 0
  fi

  printf '%s' "$files"
}

# __merge_segment <upstream> <oid> <ahead> <behind> <now_epoch>
# Sets __merge_out and __merge_w. Spends no processes; only the background
# refresh it may launch does.
__merge_segment() {
  local upstream="$1" oid="$2" ahead="$3" behind="$4" now="$5"

  # Remembered until the entry expires, the way the GitHub segments are,
  # and in the two outputs themselves: this is their only writer, so a hit
  # leaves them as they are.
  local memo="${__GIT_TOPLEVEL}#${oid}#${ahead}#${behind}"
  [[ "$memo" == "${__MG_MEMO-}" ]] && (( now <= __MG_EXPIRES )) && return 0
  __merge_out="" __merge_w=0 __MG_MEMO="$memo" __MG_EXPIRES=0
  [[ -n "$upstream" && -n "$oid" ]] || return

  # Keyed on both sides of the merge. The oid moves when you commit; the
  # behind count moves when a fetch brings something new, which is the
  # only way the upstream can change under you. An upstream force-pushed
  # to a DIFFERENT set of commits of the same length keeps the same key
  # and so keeps a stale answer until the TTL expires — the one case this
  # key cannot see, and the reason there is a TTL at all rather than
  # caching forever on an exact key.
  __cache_get "$__GIT_MERGE_CACHE_DIR" "$__GIT_MERGE_TTL" "${memo//\//%}" "$now" \
    __merge_refresh "$upstream"
  __MG_EXPIRES=$__CACHE_EXPIRES

  local files="${__CACHE_FIELDS[0]-}"

  case "$files" in
    '' | *[!0-9]* | 0) return ;;
  esac

  local text="${files} conflicting"
  __merge_out="${__C_CONFLICT}${text}${__C_OFF}  "
  (( __merge_w = ${#text} + 2 ))                 # the two spaces after it
  return 0
}

# ─── Is there a repo here at all? ───────────────────────────────────
#
# Walks up the parents in bash, so that a directory outside any repo does
# not fork git only to have it make the same walk and fail.
#
# It deliberately answers a slightly different question from git's, and
# is therefore only ever used to SKIP work, never to claim a repo exists.
# The two ways it disagrees:
#
#   inside a .git directory  it says yes where git says no. Harmless —
#                            git is forked, fails, and its answer wins.
#   GIT_DIR / GIT_WORK_TREE  it would say no where git says yes, which
#                            would silently drop the branch. Shells
#                            spawned from git hooks have these set, so
#                            they bypass the fast path entirely.
#
# $PWD is the path you typed, and git works from the real one. They part
# at a symlink: under ~/.config/nvim -> ~/dotfiles/nvim the parents of
# $PWD never reach ~/dotfiles/.git, and can reach some other repo's. So
# where a symlink is met before any .git, the real path is walked instead.
# A symlink ABOVE the .git that was found changes nothing.
#
# Which of the two to walk is worked out once per directory, in
# __walk_start, and remembered: looking for the symlink is a test per
# parent, and asking for the real path is a fork. A directory that needs
# neither costs one string comparison from then on.
#
# Sets __GIT_TOPLEVEL and __GIT_DIR as a side effect, which saves asking
# git for them. __GIT_DIR is the directory git keeps THIS worktree's state
# in: .git itself, or, where .git is a file (a linked worktree or a
# submodule), the directory its `gitdir:` line names.
__in_git_tree() {
  __GIT_TOPLEVEL="" __GIT_DIR=""
  # Let git answer whenever the environment overrides where the repo is.
  # $PWD stands in for the worktree there: it only has to key the caches.
  if [[ -n "${GIT_DIR-}" || -n "${GIT_WORK_TREE-}" ]]; then
    __GIT_TOPLEVEL="$PWD" __GIT_DIR="${GIT_DIR-}"
    return 0
  fi
  local d="$PWD" line=""
  [[ "$d" == "${__WALK_PLAIN-}" ]] || { __walk_start; d="$__WALK_FROM"; }
  while :; do
    # -e first, one stat per parent; -d and -f only once something is there.
    if [[ -e "$d/.git" ]]; then
      __GIT_TOPLEVEL="$d" __GIT_DIR="$d/.git"
      if [[ ! -d "$__GIT_DIR" ]]; then
        { read -r line < "$__GIT_DIR"; } 2>/dev/null
        __GIT_DIR="${line#gitdir: }"
        [[ "$__GIT_DIR" == /* ]] || __GIT_DIR="$d/$__GIT_DIR"
      fi
      return 0
    fi
    # Stops at / and at a path that is empty or not absolute, which has no
    # parent to go up to and would otherwise be walked forever.
    [[ "$d" == /?* ]] || return 1
    d="${d%/*}"
    [[ -z "$d" ]] && d=/
  done
}

# __walk_start
# Sets __WALK_FROM to the path __in_git_tree walks up from in this
# directory: $PWD, or the real path when a symlink comes before any .git
# on the way up. Remembers a $PWD that needs no resolving in __WALK_PLAIN,
# and one that does in __WALK_FOR.
__walk_start() {
  # Resolved on an earlier prompt, and the real path it gave is still this
  # directory (-ef: the same inode). A link pointed somewhere else and
  # re-entered with `cd .` is not.
  [[ "$PWD" == "${__WALK_FOR-}" && "$__WALK_FROM" -ef . ]] && return 0
  __WALK_PLAIN="" __WALK_FOR="" __WALK_FROM="$PWD"
  local d="$PWD"
  while :; do
    [[ -e "$d/.git" ]] && break
    if [[ -L "$d" ]]; then
      # The x keeps a newline that ends a directory's name from being
      # stripped by $( ). Empty when the directory is gone.
      __WALK_FROM=$(pwd -P 2>/dev/null && printf x) || __WALK_FROM=""
      __WALK_FROM="${__WALK_FROM%$'\n'x}"
      __WALK_FOR="$PWD"
      return 0
    fi
    [[ "$d" == /?* ]] || break
    d="${d%/*}"
    [[ -z "$d" ]] && d=/
  done
  __WALK_PLAIN="$PWD"
}

# __repo_has_remote
# True if the repo's config declares any remote at all. Read with the
# `read` builtin, where `git remote` would be a fork.
#
# Only reached when the branch has no upstream, so the common case pays
# nothing. Anything it cannot read counts as "has a remote", because the
# warning this drives should never fire on a guess.
#
# git reads a section name in any case and with any indentation, and still
# takes the old `[remote.origin]` spelling, so all three count. IFS is set
# so that `read` trims the indentation whatever the shell's IFS is.
__repo_has_remote() {
  local dir="$__GIT_DIR" common="" line IFS=$' \t\n'
  # A linked worktree's own git directory holds no config: `commondir`
  # points at the main repo's, which does.
  if [[ -f "$dir/commondir" ]]; then
    { read -r common < "$dir/commondir"; } 2>/dev/null
    [[ "$common" == /* ]] && dir="$common" || dir="$dir/$common"
  fi
  local cfg="$dir/config"
  [[ -n "$__GIT_DIR" && -f "$cfg" ]] || return 0
  while read -r line; do
    [[ "$line" == '['[Rr][Ee][Mm][Oo][Tt][Ee][[:blank:].]* ]] && return 0
  done < "$cfg"
  return 1
}

# __git_state
# Sets __git_op to the operation in progress ("MERGING", "REBASE 2/5",
# ...) or empty, and __git_op_head to the branch a rebase is rewriting.
#
# Read off the files git leaves in the git directory, in the order and
# with the words git's contrib git-prompt.sh uses: a few stat calls and
# `read`s, no fork. Mid-rebase HEAD is detached, and without this the
# branch reads as a bare sha with nothing to say why.
#
# The operation files are per worktree, which is why this reads __GIT_DIR
# (this worktree's) and not the main repo's.
__git_state() {
  __git_op="" __git_op_head=""
  local g="$__GIT_DIR" line="" step="" total=""
  [[ -n "$g" ]] || return 0

  if [[ -d "$g/rebase-merge" ]]; then
    {
      read -r __git_op_head < "$g/rebase-merge/head-name"
      read -r step  < "$g/rebase-merge/msgnum"
      read -r total < "$g/rebase-merge/end"
    } 2>/dev/null
    __git_op="REBASE"
  elif [[ -d "$g/rebase-apply" ]]; then
    {
      read -r step  < "$g/rebase-apply/next"
      read -r total < "$g/rebase-apply/last"
    } 2>/dev/null
    if   [[ -f "$g/rebase-apply/rebasing" ]]; then
      { read -r __git_op_head < "$g/rebase-apply/head-name"; } 2>/dev/null
      __git_op="REBASE"
    elif [[ -f "$g/rebase-apply/applying" ]]; then __git_op="AM"
    else                                             __git_op="AM/REBASE"
    fi
  elif [[ -f "$g/MERGE_HEAD" ]];       then __git_op="MERGING"
  elif [[ -f "$g/CHERRY_PICK_HEAD" ]]; then __git_op="CHERRY-PICKING"
  elif [[ -f "$g/REVERT_HEAD" ]];      then __git_op="REVERTING"
  elif [[ -f "$g/sequencer/todo" ]];   then
    # A pick or revert of several commits, where you committed one's
    # conflict resolution yourself: git has removed CHERRY_PICK_HEAD, and
    # only the next line of the todo says the sequence is still running.
    { read -r line < "$g/sequencer/todo"; } 2>/dev/null
    case "$line" in
      p[[:blank:]]* | pick[[:blank:]]*) __git_op="CHERRY-PICKING" ;;
      revert[[:blank:]]*)               __git_op="REVERTING" ;;
    esac
  fi
  # Last, and outside the chain: a todo naming neither still lets it through.
  [[ -z "$__git_op" && -f "$g/BISECT_LOG" ]] && __git_op="BISECTING"

  __git_op_head="${__git_op_head#refs/heads/}"
  [[ -n "$__git_op" && -n "$step" && -n "$total" ]] && __git_op+=" $step/$total"
  return 0
}

# ─── Is gh installed? ───────────────────────────────────────────────
#
# __tools_check
# Sets __HAS_GH and __HAS_JQ. Looked up on the first prompt, not when this
# file is sourced: a ~/.bashrc commonly extends PATH AFTER sourcing its
# prompt, and a gh in ~/.local/bin would be missed. Looked up again only
# when $PATH changes — `conda activate`, direnv, mise — so a gh installed
# into a directory already on PATH shows up in the next shell.
__tools_check() {
  [[ -n "${__TOOLS_PATH+set}" && "$__TOOLS_PATH" == "$PATH" ]] && return 0
  __TOOLS_PATH="$PATH" __HAS_GH=0 __HAS_JQ=0
  command -v gh &>/dev/null && __HAS_GH=1
  command -v jq &>/dev/null && __HAS_JQ=1
  return 0
}

# ─── Display width ──────────────────────────────────────────────────
#
# The fitting pass adds up columns, and bash's ${#s} counts characters.
# The two differ for East Asian Wide and Fullwidth characters — CJK, Hangul,
# fullwidth forms, most emoji — which take two columns each: counted as
# one, a path or a branch containing them measures short and the right
# side draws over its end. Counting a combining mark or other zero-width
# character as one column is the opposite error and is left alone: it
# measures LONG, which costs a column of slack and never an overlap.
#
# The ranges are every code point Unicode 16.0.0 gives an East Asian
# Width of W or F (EastAsianWidth.txt), generated rather than typed:
#
#   python3 -c 'import unicodedata as u; ...east_asian_width(chr(cp)) in ("W","F")'
#
# Paired arrays, sorted, so a lookup is a binary search: about seven
# comparisons per non-ASCII character, and none at all for an ASCII string.
__WIDE_LO=(0x1100 0x231A 0x2329 0x23E9 0x23F0 0x23F3 0x25FD 0x2614 0x2630
  0x2648 0x267F 0x268A 0x2693 0x26A1 0x26AA 0x26BD 0x26C4 0x26CE 0x26D4 0x26EA
  0x26F2 0x26F5 0x26FA 0x26FD 0x2705 0x270A 0x2728 0x274C 0x274E 0x2753 0x2757
  0x2795 0x27B0 0x27BF 0x2B1B 0x2B50 0x2B55 0x2E80 0x2E9B 0x2F00 0x2FF0 0x3041
  0x3099 0x3105 0x3131 0x3190 0x31EF 0x3220 0x3250 0xA490 0xA960 0xAC00 0xF900
  0xFE10 0xFE30 0xFE54 0xFE68 0xFF01 0xFFE0 0x16FE0 0x16FF0 0x17000 0x18800
  0x18CFF 0x1AFF0 0x1AFF5 0x1AFFD 0x1B000 0x1B132 0x1B150 0x1B155 0x1B164
  0x1B170 0x1D300 0x1D360 0x1F004 0x1F0CF 0x1F18E 0x1F191 0x1F200 0x1F210
  0x1F240 0x1F250 0x1F260 0x1F300 0x1F32D 0x1F337 0x1F37E 0x1F3A0 0x1F3CF
  0x1F3E0 0x1F3F4 0x1F3F8 0x1F440 0x1F442 0x1F4FF 0x1F54B 0x1F550 0x1F57A
  0x1F595 0x1F5A4 0x1F5FB 0x1F680 0x1F6CC 0x1F6D0 0x1F6D5 0x1F6DC 0x1F6EB
  0x1F6F4 0x1F7E0 0x1F7F0 0x1F90C 0x1F93C 0x1F947 0x1FA70 0x1FA80 0x1FA8F
  0x1FACE 0x1FADF 0x1FAF0 0x20000 0x30000)
__WIDE_HI=(0x115F 0x231B 0x232A 0x23EC 0x23F0 0x23F3 0x25FE 0x2615 0x2637
  0x2653 0x267F 0x268F 0x2693 0x26A1 0x26AB 0x26BE 0x26C5 0x26CE 0x26D4 0x26EA
  0x26F3 0x26F5 0x26FA 0x26FD 0x2705 0x270B 0x2728 0x274C 0x274E 0x2755 0x2757
  0x2797 0x27B0 0x27BF 0x2B1C 0x2B50 0x2B55 0x2E99 0x2EF3 0x2FD5 0x303E 0x3096
  0x30FF 0x312F 0x318E 0x31E5 0x321E 0x3247 0xA48C 0xA4C6 0xA97C 0xD7A3 0xFAFF
  0xFE19 0xFE52 0xFE66 0xFE6B 0xFF60 0xFFE6 0x16FE4 0x16FF1 0x187F7 0x18CD5
  0x18D08 0x1AFF3 0x1AFFB 0x1AFFE 0x1B122 0x1B132 0x1B152 0x1B155 0x1B167
  0x1B2FB 0x1D356 0x1D376 0x1F004 0x1F0CF 0x1F18E 0x1F19A 0x1F202 0x1F23B
  0x1F248 0x1F251 0x1F265 0x1F320 0x1F335 0x1F37C 0x1F393 0x1F3CA 0x1F3D3
  0x1F3F0 0x1F3F4 0x1F43E 0x1F440 0x1F4FC 0x1F53D 0x1F54E 0x1F567 0x1F57A
  0x1F596 0x1F5A4 0x1F64F 0x1F6C5 0x1F6CC 0x1F6D2 0x1F6D7 0x1F6DF 0x1F6EC
  0x1F6FC 0x1F7EB 0x1F7F0 0x1F93A 0x1F945 0x1F9FF 0x1FA7C 0x1FA89 0x1FAC6
  0x1FADC 0x1FAE9 0x1FAF8 0x2FFFD 0x3FFFD)

# __display_width <string>
# Sets __DW to the columns <string> occupies. Spends no processes.
#
# Only the non-ASCII characters are visited: deleting the ASCII ones
# leaves, for a typical path, nothing — and walking a UTF-8 string with
# ${s:i:1} is quadratic. The caller also remembers the answer for as long
# as the string stays the same, so this runs once per directory.
__display_width() {
  local rest="${1//[[:ascii:]]/}" c cp lo hi mid i extra=0
  __DW=${#1}
  for (( i = 0; i < ${#rest}; i++ )); do
    c="${rest:i:1}"
    # The code point, in a UTF-8 locale. In any other, bytes, all below
    # the first wide range, so the string measures as its length.
    printf -v cp '%d' "'$c"
    lo=0 hi=$(( ${#__WIDE_LO[@]} - 1 ))
    while (( lo <= hi )); do
      mid=$(( (lo + hi) / 2 ))
      if   (( cp < __WIDE_LO[mid] )); then hi=$(( mid - 1 ))
      elif (( cp > __WIDE_HI[mid] )); then lo=$(( mid + 1 ))
      else (( ++extra )); break
      fi
    done
  done
  (( __DW += extra ))
  return 0
}

# ─── The prompt ─────────────────────────────────────────────────────
#
# Sets __PS1_CONDA and __PS1_GIT for PS1 to read, then prints the right
# side at the right edge using ANSI cursor positioning (\033[{col}G)
# followed by a carriage return, so PS1 redraws over it from column 0.
# Where it prints the right side it first moves to a line of its own, if
# the last command left the cursor mid-line (see the end of __prompt_draw).

# The PROMPT_COMMAND entry. It runs FIRST (see the bottom of this file),
# so a hook after it in the same entry reads $? from this function. It
# hands your last command's status back on the way out: anything else is
# a lie to a hook that shows or acts on exit codes. (A hook in another
# entry of a PROMPT_COMMAND array gets the status from bash itself.)
#
# Everything a directory with no repo needs is done here, and __prompt_draw
# is entered only inside one. bash copies a function's whole body each time
# it is called and sets up every local before the first test, so an early
# return from __prompt_draw would not be cheap.
__prompt_render() {
  local __pr_status=$?

  __PS1_CONDA=""
  if [[ -n "${CONDA_DEFAULT_ENV-}" ]]; then
    __PS1_CONDA="${__NP_ON}${__C_CONDA}${__NP_OFF}(${CONDA_DEFAULT_ENV})${__NP_ON}${__C_OFF}${__NP_OFF} "
  fi

  # Cleared before the git call, not after it: leaving a repo has to drop
  # the branch, and skipping the draw is the path that does it. The same
  # goes for __PR_LIVE: outside a repo there is nothing to fit again on a
  # resize (see __prompt_winch).
  __PS1_GIT="" __PR_LIVE=0 __PR_HELD=0

  # Skip the fork entirely in directories with no repo above them — see
  # __in_git_tree for why it is safe to trust a "no" here.
  __in_git_tree && __prompt_draw
  # Keeps bash-preexec out of the prompt's own key handlers until PS0
  # (see the bottom of this file). Only while PS0 still clears it: one
  # that was replaced would leave your preexec hooks off for good.
  [[ "${PS0-}" == *"$__PR_RUN"* ]] && __bp_inside_preexec=1
  return "$__pr_status"
}

# __split_lines <text>
# Sets __LINES to the lines of <text>. One expansion, where the obvious
# `while read ...; done <<< "$text"` is a system call per BYTE: bash feeds
# a here-string through a pipe, and `read` cannot take more than one byte
# at a time from a pipe without swallowing what belongs to the next reader.
# Its own function so that IFS and noglob (`local -`) are both put back on
# return; noglob, or a path with a * in it would expand.
__split_lines() {
  local IFS=$'\n' -
  set -f
  # shellcheck disable=SC2206  # splitting is the point
  __LINES=($1)
}

# __git_status
# Sets __GIT_STATUS to what git says about this worktree, and fails when
# git does.
#
# The one process this prompt spends. --no-optional-locks keeps it from
# taking the index lock, so pressing Enter cannot contend with a rebase
# running in another terminal.
#
# diff.ignoreSubmodules=dirty keeps git from starting another git in each
# submodule to look for edits there. A submodule on a commit other than the
# recorded one still counts as changed; edits inside it show in its own
# prompt. Given as -c, a default, and not as --ignore-submodules, which
# overrides: a submodule you have set `submodule.<name>.ignore` on keeps
# that setting, so one marked `all` stays out of the counts as it stays out
# of `git status`. A diff.ignoreSubmodules of your own is overridden.
#
# `exec`, because without it this is two processes: bash forks a subshell
# for the $( ), and the subshell forks again to run git. With it the
# subshell becomes git. CI counts the processes a prompt starts.
#
# A function of its own, with one caller, so that there is somewhere to
# stand in for git: the speed check in .github/ci/perf.bash replaces this
# with a recorded status. The $( ) is in here rather than around the call
# for that check's sake too — replaced, nothing forks at all — and
# because an exec outside one would replace your shell.
__git_status() {
  __GIT_STATUS=$(exec git -c diff.ignoreSubmodules=dirty --no-optional-locks \
                   status --porcelain=v2 --branch 2>/dev/null)
}

__prompt_draw() {
  local line xy ab text
  local head="" oid="" staged=0 unstaged=0 untracked=0 unmerged=0 ahead=0 behind=0
  # The upstream's NAME, not a flag: the merge check below needs something
  # to merge against, and emptiness says there is no upstream at all.
  local upstream=""

  # A repaint (see __prompt_repaint) fits the status this prompt was drawn
  # from to a new width: no second git.
  if [[ -z "${__pr_repaint-}" ]]; then
    __git_status || return
  fi

  __split_lines "$__GIT_STATUS"
  for line in "${__LINES[@]}"; do
    case "$line" in
      '# branch.oid '*)  oid="${line#'# branch.oid '}" ;;
      '# branch.head '*) head="${line#'# branch.head '}" ;;
      '# branch.upstream '*) upstream="${line#'# branch.upstream '}" ;;
      '# branch.ab '*)   ab="${line#'# branch.ab '}"      # "+2 -3"
                         ahead="${ab%% *}";  ahead="${ahead#+}"
                         behind="${ab##* }"; behind="${behind#-}" ;;
      # 1 = tracked change, 2 = rename/copy. Columns 3-4 are XY: X is the
      # staged state, Y the unstaged one, '.' meaning unchanged. Pre-
      # increment, because (( n++ )) evaluates to 0 the first time and so
      # returns a non-zero status.
      '1 '* | '2 '*)     xy="${line:2:2}"
                         [[ "${xy:0:1}" == . ]] || (( ++staged ))
                         [[ "${xy:1:1}" == . ]] || (( ++unstaged )) ;;
      '? '*)             (( ++untracked )) ;;
      # u = unmerged: a path an operation left conflicted. It has neither
      # staged nor unstaged meaning.
      'u '*)             (( ++unmerged )) ;;
    esac
  done

  # An unborn branch reports "(initial)" — a placeholder, not a sha, and
  # nothing to ask GitHub about.
  [[ "$oid" == '(initial)' ]] && oid=""
  # porcelain v2 says "(detached)", so the sha is shown instead, cut to
  # seven characters.
  #
  # prot_branch stays empty while detached, because what is displayed then
  # is a sha, and protection rules attach to branch names.
  local prot_branch=""
  __git_state
  if [[ "$head" == '(detached)' ]]; then
    # Mid-rebase, the branch being rewritten is the useful name, and it is
    # what git-prompt.sh shows; otherwise the sha.
    head="${__git_op_head:-${oid:0:7}}"
  else
    prot_branch="$head"
  fi

  # Right side, one variable per segment, each with its visible width.
  # Built separately rather than concatenated as it goes, because the
  # fitting pass below removes individual pieces — appending would mean
  # rebuilding the whole string to drop one. A count's width is measured
  # off its own text, plus the two spaces every segment ends with; an
  # icon's comes from its __IW_.
  local r_unmerged="" r_staged="" r_unstaged="" r_untracked="" r_sync="" r_conflict="" r_gh=""
  local w_unmerged=0 w_staged=0 w_unstaged=0 w_untracked=0 w_sync=0 w_conflict=0 w_gh=0

  # First on the line and in the conflict color: these are the files
  # standing between you and finishing the merge or rebase in progress.
  if (( unmerged )); then
    text="${unmerged} unmerged"
    r_unmerged="${__C_CONFLICT}${text}${__C_OFF}  "
    (( w_unmerged = ${#text} + 2 ))
  fi
  if (( staged )); then
    text="${staged} staged"
    r_staged="${__C_STAGED}${text}${__C_OFF}  "
    (( w_staged = ${#text} + 2 ))
  fi
  # "unstaged", not "modified": porcelain v2's Y column is literally the
  # unstaged state, and the word pairs with "N staged".
  if (( unstaged )); then
    text="${unstaged} unstaged"
    r_unstaged="${__C_UNSTAGED}${text}${__C_OFF}  "
    (( w_unstaged = ${#text} + 2 ))
  fi
  # Counts porcelain ENTRIES, not files. Git's default -unormal collapses
  # an untracked directory into one `?` line, so a new build/ holding 500
  # files reads as 1: the things you would have to act on. A true file
  # count means -uall, the untracked mode that costs time on a large tree.
  if (( untracked )); then
    text="${untracked} untracked"
    r_untracked="${__C_UNTRACKED}${text}${__C_OFF}  "
    (( w_untracked = ${#text} + 2 ))
  fi
  # One segment, not two, because the fitting pass drops them together: 🔼
  # alone after 🔽 was dropped would read as "you are only ahead", which is
  # a different and wrong statement. Two independent ifs inside it, not a
  # third glyph for both at once: seeing 🔼 and 🔽 together IS the diverged
  # signal.
  if (( ahead )); then
    r_sync="${__I_AHEAD}${ahead}"
    (( w_sync = ${#ahead} + __IW_AHEAD ))
  fi
  if (( behind )); then
    # ONE space between the arrows, where every other gap on this line is
    # two: they are one segment.
    [[ -n "$r_sync" ]] && { r_sync+=" "; (( ++w_sync )); }
    r_sync+="${__I_BEHIND}${behind}"
    (( w_sync += ${#behind} + __IW_BEHIND ))
  fi
  # The two-space separator every right-side segment ends with, added once
  # for the pair rather than once per arrow.
  [[ -n "$r_sync" ]] && { r_sync+="  "; (( w_sync += 2 )); }

  # The bracketed slot is CI status, or, where the repo has no remote at
  # all, a warning: nothing here is backed up. There is no point asking
  # GitHub about a repo GitHub has never heard of.
  #
  # Keyed on "no remote configured", NOT on "no upstream". A branch you
  # have created and not yet pushed has no upstream and is completely
  # normal — warning about that would nag on every new branch.
  #
  # The globe/lock and shield are gated on the same condition: a repo with
  # no remote has no GitHub visibility to report and no rules that could
  # apply to it.
  local r_vis="" w_vis=0 r_shield="" w_shield=0 r_pr="" w_pr=0
  if [[ -z "$upstream" ]] && ! __repo_has_remote; then
    text="[no origin]"
    r_gh="${__C_WARN}${text}${__C_OFF}"
    (( w_gh = ${#text} ))
  else
    # Read once and handed to every segment, so they agree on what "now" is.
    local now="$EPOCHSECONDS"
    __tools_check

    __repo_meta_segment "$prot_branch" "$now"
    r_vis="$__repo_pre"     w_vis=$__repo_pre_w
    r_shield="$__repo_post" w_shield=$__repo_post_w
    r_pr="${__repo_pr-}"    w_pr=${__repo_pr_w:-0}

    # Only when diverged. Behind-alone fast-forwards and cannot conflict,
    # so this never starts outside the state the two arrows already show.
    if (( ahead && behind )); then
      __merge_segment "$upstream" "$oid" "$ahead" "$behind" "$now"
      r_conflict="$__merge_out"
      (( w_conflict = __merge_w ))
    fi

    __gh_segment "$oid" "$prot_branch" "$now"
    r_gh="$__gh_out"
    (( w_gh = __gh_w ))
  fi

  # ─── Fitting ────────────────────────────────────────────────────────
  #
  # Everything above built the widest prompt this directory could want.
  # The right side is drawn first at column (cols - w) and PS1 is then
  # drawn over it from column 0, so anything the left side reaches, it
  # destroys. Fitting the right side to the TERMINAL is not enough: it has
  # to fit beside the left side.
  #
  # $COLUMNS is maintained by bash itself (`shopt -s checkwinsize`, which
  # bash 5 defaults on), which is why this does not shell out to `tput
  # cols`. It updates on resize, and __prompt_repaint then fits the prompt
  # on screen again.
  local cols="${COLUMNS:-80}"

  # The left side's own text is never shortened: the path, the machine
  # name and the conda env are how you know WHERE you are.
  #
  # Measured off PS1 itself: the part before ${__PS1_GIT} — or before its
  # first line break, for a PS1 with no branch in it — expanded by ${x@P},
  # which is bash's own prompt expansion as a parameter operator, so no
  # fork. What is invisible goes first: PS1's own \[ ... \] spans are cut
  # from the template (${x@P} drops the markers but keeps what they wrap),
  # then the \001..\002 runs that variables such as __PS1_CONDA carry.
  # One template, so neither editing PS1 nor overriding it after sourcing
  # can skew the fitting.
  #
  # The template half depends on nothing but PS1's own text, so it is
  # remembered until PS1 changes; only the expansion runs every time.
  local ltext
  if [[ "$PS1" != "${__LT_FOR-}" ]]; then
    ltext="${PS1%%'${__PS1_GIT}'*}"
    ltext="${ltext%%'\n'*}"
    while [[ "$ltext" == *'\['*'\]'* ]]; do
      ltext="${ltext%%'\['*}${ltext#*'\]'}"
    done
    __LT_FOR="$PS1" __LT="$ltext"
  fi
  ltext="${__LT@P}"
  while [[ "$ltext" == *$'\001'*$'\002'* ]]; do
    ltext="${ltext%%$'\001'*}${ltext#*$'\002'}"
  done
  # Columns, not characters (see __display_width), and remembered until
  # the text changes — in practice, until you cd.
  if [[ "$ltext" != "${__LW_FOR-}" ]]; then
    __display_width "$ltext"
    __LW_FOR="$ltext" __LW=$__DW
  fi
  local lw=$__LW

  # The branch and its two decorations sit on the left as well, and are
  # the only part of it that may go. An operation in progress is part of
  # the branch — `main|MERGING` — and goes with it, never before it.
  local r_branch="$head" w_branch=0
  if [[ -n "$head" ]]; then
    if [[ "$head" != "${__HW_FOR-}" ]]; then
      __display_width "$head"
      __HW_FOR="$head" __HW=$__DW
    fi
    (( w_branch = __HW + 1 ))
  fi
  [[ -n "$__git_op" ]] && (( w_branch += ${#__git_op} + 1 ))

  # Least useful goes first. Dirty-state counts go first — `git status`
  # answers those on demand. Then ahead/behind. Then CI, which is a fact
  # about a commit you already pushed. Then repo visibility, which you
  # rarely need reminding of. Then the pull request's number, which `gh pr
  # view` answers too. `N conflicting` outlives all of them because
  # it is the only one warning about damage you are about to do, and `N
  # unmerged` outlives that because it is damage already done. 🛡️ outlives
  # both because committing to a protected branch is a mistake you make
  # BEFORE you read a status line. The branch name is last: a prompt that
  # has lost everything else is still worth having with it.
  #
  # Dropping a piece empties its r_ AND zeroes its w_, so the widths are
  # the one record of what is left. The final check below adds them up
  # again and does not reuse the loop's running total: if the two ever
  # disagreed, the right side would go undrawn.
  #
  # A right side keeps __PR_GAP columns clear between it and the left
  # side: its segments end with spaces, but nothing begins one, so a
  # segment that only just fits would start in the column after the left
  # side ends, against it. In WezTerm, which draws 🛡️ over two columns but
  # keeps it in one cell, it would start under the icon.
  local seg n wr=$(( w_unmerged + w_staged + w_unstaged + w_untracked + w_sync + w_conflict + w_gh ))
  local total=$(( lw + w_vis + w_branch + w_shield + w_pr + wr ))
  if (( total + (wr ? __PR_GAP : 0) >= cols )); then
    for seg in untracked unstaged staged sync gh vis pr conflict unmerged shield branch; do
      n="w_$seg"
      (( total -= ${!n} ))
      case "$seg" in vis|pr|shield|branch) ;; *) (( wr -= ${!n} )) ;; esac
      printf -v "r_$seg" ''
      printf -v "w_$seg" 0
      (( total + (wr ? __PR_GAP : 0) < cols )) && break
    done
  fi
  local w=$(( w_unmerged + w_staged + w_unstaged + w_untracked + w_sync + w_conflict + w_gh ))

  # Assembled here rather than where the branch was parsed, because
  # neither the decorations nor the fitting are known until now. The
  # emoji are deliberately OUTSIDE the \001..\002 color markers: they
  # are visible characters and readline has to count them, where the
  # color bytes are invisible and it must not.
  __PS1_GIT=""
  if [[ -n "$r_branch" ]]; then
    local op=""
    [[ -n "$__git_op" ]] && op="${__NP_ON}${__C_WARN}${__NP_OFF}|${__git_op}${__NP_ON}${__C_OFF}${__NP_OFF}"
    __PS1_GIT=" ${r_vis}${__NP_ON}${__C_BRANCH}${__NP_OFF}${r_branch}${__NP_ON}${__C_OFF}${__NP_OFF}${op}${r_shield}${r_pr}"
  fi

  # The right side ends one column short of the edge (see the printf
  # below), so a top line that has one is cols - 1 wide.
  local lgit=$(( w_vis + w_branch + w_shield + w_pr ))
  __PR_RIGHT="" __PR_RW=0 __PR_TOPW=$(( lw + lgit ))
  if (( w > 0 && lw + lgit + w + __PR_GAP < cols )); then
    __PR_RIGHT="${r_unmerged}${r_staged}${r_unstaged}${r_untracked}${r_sync}${r_conflict}${r_gh}"
    __PR_RW=$w __PR_TOPW=$(( cols - 1 ))
  fi
  __PR_LIVE=1 __PR_SEEN=$cols
  # A repaint draws the line itself (see __prompt_repaint).
  [[ -n "${__pr_repaint-}" ]] && return 0
  __PR_STALE=0

  # The right side ends with \r, so PS1 is drawn from column 0 of this
  # line, over whatever a command left on it by not ending its output with
  # a newline. So first, zsh's way of keeping that output without asking
  # the terminal where the cursor is: a reverse-video % and then spaces to
  # one short of the full width. From column 0 that stops in the last
  # column, and the \r and the erase that follow wipe it. From anywhere
  # else it wraps onto the next line, which leaves the output, and the %
  # that says it ended without a newline, on the line above.
  if (( __PR_RW )); then
    printf '\033[7m%%\033[27m%*s\r\033[K\033[%dG%s\r' $(( cols - 1 )) '' \
      $(( cols - __PR_RW )) "$__PR_RIGHT"
  fi
  return 0
}

# ─── Resizing ───────────────────────────────────────────────────────
#
# readline repaints only the last line of the prompt when the window
# changes size, so the line above keeps a right side fitted to the old
# width. These two fit it again and repaint that line.
#
# The hard part is finding the line. The cursor is somewhere in what you
# typed, which may wrap onto several rows, and a trap cannot see it
# (READLINE_LINE is set only inside `bind -x`). So the WINCH trap does not
# draw: it asks the terminal for a status report (DSR 5, `\e[5n`), whose
# answer is always the same four bytes, `\e[0n`. They arrive as input, and
# readline runs __prompt_repaint on them as on a key bound with `bind -x`.
# Before it runs such a key, bash clears the rows the input takes and puts
# the cursor at the start of the first, and after, it draws the prompt's
# last line and the input again from there. That start is a known place,
# however long the input.
#
# From there the top line is above, on one row, or, in a terminal that
# re-wraps lines on resize (WezTerm, kitty, Ghostty, tmux), on
# ceil(width / columns) rows once the window is narrower than it. The
# repaint goes up that many, clears to the end of the screen and draws the
# line for the new width, on as many rows as that takes.
#
# Unless the top line is above the screen. A terminal keeps the bottom of
# the screen where it is when the window gets shorter, so the top rows go
# into scrollback, where nothing can reach them, and come back when it gets
# taller again. A cursor movement stops at the top of the screen, so the
# repaint would clear and draw from there, leave the rest of the old line
# in scrollback, and a window widened again would join the two into one
# long line. So the repaint first asks where the cursor is (DSR 6,
# `\e[6n`) and, if the top line is above the screen, only moves the input
# to where it starts; the next resize that brings the top line back on
# screen repaints it. In a window shorter than the prompt, then, the top
# line stays as the terminal re-wrapped it until the window grows.
#
# It acts only while a prompt waits for input. __PR_LIVE is set when one
# is drawn and cleared by the expansion of PS0, which bash expands after
# reading a command and before running it, and of PS2, the continuation
# prompt, which puts the top line out of reach.
#
# One thing it changes: a resize during a reverse search (Ctrl-R) ends the
# search and keeps the line found, since the answer starts with ESC, which
# ends a search.

# The WINCH trap. A trap on WINCH replaces bash's own handler, which kept
# $COLUMNS current while a builtin such as `read` waits; readline keeps it
# current at a prompt, but outside one it would go stale and the next
# prompt would be fitted to the old width. checkwinsize reads the size
# again after every child process, so outside a prompt a subshell, one
# fork per resize, stands in for the handler.
__prompt_winch() {
  if (( __PR_LIVE )); then
    printf '\033[5n'
  else
    ( : )
  fi
}

# __prompt_ask [text]
# Prints <text>, then asks the terminal where the cursor is (DSR 6), from
# the right edge, so that the column it answers with is the window's width.
# Sets the caller's __pa_row, counted from 1, and __pa_wide, both 0 without
# an answer, and sets __pa_lost to 1 when it swallowed a status report that
# would have repainted a later resize. Leaves the cursor at the start of
# its row.
#
# The answer, `\e[ROW;COLR`, is read here, so readline never sees it; -n
# puts the terminal in the mode that returns it without a newline, with a
# generous cap so a fast live drag (e.g. Wayland 60-144 Hz configure bursts
# queueing dozens of `\e[0n`s) cannot stop early and leak `\e[ROW;COLR`
# into readline. What arrives before it is dropped: status reports, or keys
# typed while the window was being dragged.
__prompt_ask() {
  local ans raw=""
  __pa_row=0 __pa_wide=0
  printf '%s\033[999C\033[6n' "${1-}"
  if IFS= read -rs -d R -n 4096 -t 2 raw && [[ "$raw" == *$'\e['*';'* ]]; then
    ans="${raw##*$'\e['}"
    [[ "${ans%%;*}" != *[!0-9]* ]] && __pa_row=${ans%%;*}
    [[ "${ans#*;}" != *[!0-9]* ]] && __pa_wide=${ans#*;}
  fi
  [[ "$raw" == *$'\e[0n'* ]] && __pa_lost=1
  printf '\r'
}

# Bound to `\e[0n`, the terminal's answer (see above).
#
# The cursor is at the start of the row readline last drew the input
# from, and that is not always where the input starts. readline lays the
# input out again after a resize as if the terminal had not re-wrapped
# it, starting as many rows up as the cursor's row in it at the OLD width.
# Where the cursor's row in it at the new width differs, the start is off
# by the difference: narrower, a stale row of the input is left above it;
# wider, readline has drawn over the top line. So the distance up to the
# top line is its own rows plus that difference, from READLINE_POINT and
# __PR_SEEN, the width readline last laid the input out at. Zero means
# readline's drawing is where the top line starts. Less means it went
# higher, into your output, when input that took many rows in a narrow
# window fits in fewer: from a window one column wide, a row for each
# character. The top line is that many rows down, and the repaint starts
# there, so your output above it stays; only the row readline drew over
# is lost, which bash cleared before the repaint ran.
__prompt_repaint() {
  (( __PR_LIVE )) || return 0
  local cols="${COLUMNS:-0}" up left last vis="" dw full wrap out
  local __pa_row=0 __pa_wide=0 __pa_lost=0 __pr_repaint=1
  # The line on screen, to find it by, and to put back if it is left there.
  local git="$__PS1_GIT" right="$__PR_RIGHT" rw=$__PR_RW topw=$__PR_TOPW seen=$__PR_SEEN
  (( cols > 0 && seen > 0 )) || return 0
  # The two lines of the prompt, as PS1 draws them, without readline's
  # \001 \002 markers, which are not for the terminal. A PS1 of one line
  # has no line above to repaint.
  left="${PS1@P}"
  [[ "$left" == *$'\n'* ]] || return 0
  # Of its last line, what shows: not what \[ \] mark as taking no room
  # (\001 \002 once expanded), such as colors and the marks a terminal's
  # shell integration adds (WezTerm's OSC 133), which would count as
  # columns and put the top line a row higher than it is.
  last="${left##*$'\n'}"
  while [[ "$last" == *$'\001'*$'\002'* ]]; do
    vis+="${last%%$'\001'*}"
    last="${last#*$'\002'}"
  done
  __display_width "${vis}${last}${READLINE_LINE:0:READLINE_POINT}"
  dw=$__DW
  # Where the terminal and this can disagree on the top line's width, take
  # the smaller distance up: one too few leaves a stale row, as readline
  # alone does, where one too many draws over a line of your output. So it
  # leaves out the spaces the right side ends with, which a terminal may
  # drop when it re-wraps.
  #
  # And an icon spelled with the U+FE0F variation selector, such as 🛡️,
  # counts as one column here even though newer terminals (e.g. WezTerm with
  # unicode_version = 14) give it two: stock WezTerm (unicode_version = 9)
  # and older terminals keep it in one cell, so counting it as one stays on
  # the smaller-distance side and never erases a line of output above.
  # Where the line ends is set by the right side when there is one, which
  # is placed by column, and by the left side otherwise.
  local top="${left%%$'\n'*}" tail="$right" vs=$'\xef\xb8\x8f' bare
  (( rw )) && top="$right"
  bare="${top//"$vs"/}"
  (( full = __PR_STALE + topw - (${#top} - ${#bare}) / ${#vs} ))
  if (( rw )); then
    while [[ "$tail" == *' ' ]]; do tail="${tail% }"; (( --full )); done
  fi

  # The line for the new width is made first, and the terminal is asked for
  # its width last, with nothing slow between its answer and the drawing. In
  # a drag the window goes on changing meanwhile, and rows counted for a
  # width it no longer has are the wrong rows to clear.
  #
  # The width to make it for is read again first, by a subshell (see
  # __prompt_winch). readline does not see a resize that arrives while one
  # of its keys runs a command, as this one does, so $COLUMNS, and readline's
  # copy, can be left at an old width for good, and the last step of a drag
  # without a repaint. An answer that is not $COLUMNS even so means the
  # window changed since, or that this bash (5.2) does not read the size
  # after a subshell here; assigning COLUMNS gives readline the width too.
  # The line is then made again: a few times, not until it settles, in case
  # the terminal and the kernel never agree. VTE (GNOME Terminal) answers
  # once per frame it draws, so each question is up to 16 ms in which the
  # window can change once more.
  for _ in 1 2 3; do
    ( : )
    cols=$COLUMNS
    __prompt_draw
    left="${PS1@P}"         # after: fitted again, the branch may come or go
    left="${left%%$'\n'*}"
    left="${left//[$'\001\002']/}"
    # One row or more: narrower than the left side, it is more, and the
    # terminal wraps it. One that fits is drawn with wrapping off (DECAWM):
    # if the window is narrower by the time it is drawn, a right side that
    # wrapped would leave a piece of itself where no later repaint looks.
    wrap="" out=""
    (( __PR_TOPW < cols )) && wrap=1
    (( __PR_RW )) && printf -v out '\033[%dG%s' $(( cols - __PR_RW )) "$__PR_RIGHT"
    # It ends with NEL (ESC E), not a newline: bash writes out what it has at
    # every newline, and a resize could come between the drawing and the
    # question about the width that has to go with it.
    out=$'\r\033[J'"${wrap:+$'\033[?7l'}${out}"$'\r'"${left}${wrap:+$'\033[?7h'}"$'\033E'
    __prompt_ask
    (( __pa_wide > 1 && __pa_wide != cols )) || break
    COLUMNS=$__pa_wide
  done

  # The rows the top line takes, then the rows of the input above the
  # cursor, less those readline went up for it (see above). A cursor at the
  # end of an input that exactly fills its rows counts as on the last of
  # them, where the terminal leaves it, and not on the row below, where
  # readline puts it.
  local vnew=$(( dw / cols ))
  if (( READLINE_POINT == ${#READLINE_LINE} && dw > 0 && dw % cols == 0 )); then
    (( --vnew ))
  fi
  (( up = (full + cols - 1) / cols + vnew - dw / seen ))
  # Rows a drag left behind (see the end of this function) that have gone
  # above the screen are out of reach for good. They do not keep the top
  # line, if that is still on it, from its repaint.
  if (( __pa_row > 0 && up >= __pa_row && __PR_STALE > 0 &&
        (full - __PR_STALE + cols - 1) / cols + vnew - dw / seen < __pa_row )); then
    (( up = __pa_row - 1 ))
  fi

  # Two cases leave the top line as it is, for the next repaint to find by
  # the width it was drawn at, and only note the width readline laid the
  # input out at. __PR_HELD keeps Enter (__prompt_accept) off the line,
  # which is not where it looks.
  if (( __pa_wide > 0 && __pa_wide != cols )) || (( __pa_row > 0 && up >= __pa_row )); then
    __PS1_GIT="$git" __PR_RIGHT="$right" __PR_RW=$rw __PR_TOPW=$topw
    __PR_SEEN=$cols __PR_HELD=1
    if (( __pa_wide > 0 && __pa_wide != cols )); then
      # Still not $COLUMNS. The window is changing now, and that resize
      # repaints, if its report was not swallowed here. Or bash has the wrong
      # width: readline takes a window one column wide to be 80 (it treats a
      # width of 1 as unknown), and lays the input out for 80 columns.
      # Nothing drawn here could be right.
      (( __pa_wide > 1 && __pa_lost )) && printf '\033[5n'
      return 0
    fi
    # The top line is above the screen: up to where the input starts (or
    # down, where readline drew it over the top line), and clear from there,
    # and the input is drawn again after this returns.
    (( up -= (full + cols - 1) / cols ))
    out=$'\r\033[J'
  else
    __PR_HELD=0
  fi

  # Up (or down) to the line, and draw from there to the end of the screen:
  # the input is drawn again after this returns. All in one write.
  if (( up > 0 )); then
    out=$'\033['"${up}A${out}"
  elif (( up < 0 )); then
    out=$'\033['"$(( -up ))B${out}"
  fi
  if (( __PR_HELD )); then
    printf '%s' "$out"
    return 0
  fi
  # The width again, in that same write, so it is the width the drawing met:
  # WezTerm holds output for some milliseconds before it acts on it, and in a
  # drag on a fast display the window narrows in that time, at every step.
  # The next repaint has to know what that did. The line is as wide as the
  # window and no wider. And the old one, wrapped onto more rows than were
  # cleared, still has its first rows above, which __PR_STALE counts in
  # columns: to the terminal they and the new line are one long line.
  __pa_lost=0 __PR_STALE=0
  __prompt_ask "$out"
  if (( __pa_wide > 1 && __pa_wide != cols )); then
    [[ -n "$wrap" ]] && (( __PR_TOPW > __pa_wide )) && __PR_TOPW=$__pa_wide
    (( up = (full + __pa_wide - 1) / __pa_wide - (full + cols - 1) / cols ))
    (( up > 0 )) && __PR_STALE=$(( up * __pa_wide ))
    (( __pa_lost )) && printf '\033[5n'
  fi
  return 0
}

# Bound to Enter (see the bottom of this file). The prompt you leave goes
# into scrollback, where nothing can repaint it, and where a terminal that
# re-wraps lines breaks a right side that reached the edge across two rows
# the next time the window narrows. So it erases the right side first, as
# zsh's TRANSIENT_RPROMPT does: an old prompt keeps the left side, which
# says where the command ran, and is too short to wrap.
#
# Called as __prompt_repaint is, so the cursor is at the start of the
# input and the top line is the row above. Only where that is sure: a top
# line on one row, at the width it was drawn at, and on the screen.
__prompt_accept() {
  (( __PR_LIVE && __PR_RW && !__PR_HELD && COLUMNS == __PR_SEEN && __PR_TOPW < COLUMNS )) || return 0
  printf '\033[A\033[%dG\033[K\r\033[B' $(( COLUMNS - __PR_RW ))
  __PR_RW=0
  return 0
}

# PS1: the left side, then a second line to type on.
#
# Single-quoted, so ${__PS1_CONDA} and ${__PS1_GIT} are expanded at prompt
# time rather than right now. That is safe against hostile branch names:
# bash does not re-expand the result of a parameter expansion, so a branch
# called `$(rm -rf ~)` renders as those literal characters.
#
# The colors come in through variables too, inside \[ \]: bash decodes the
# \[ \] escapes first and expands variables after, so the color bytes land
# between the zero-width markers where readline expects them.
PS1='${__PS1_CONDA}\[${__C_HOST}\]\u@\h\[${__C_OFF}\] \[${__C_PATH}\]\w\[${__C_OFF}\]${__PS1_GIT}\n\$ '

# Prepend, do not assign. Other tools hook PROMPT_COMMAND too -- `zoxide
# init bash` adds __zoxide_hook, the only thing that teaches `z` where you
# have been -- and a plain `PROMPT_COMMAND=` would throw theirs away with no
# error, in whichever order the two were sourced. Where PROMPT_COMMAND is
# an array, as Fedora's systemd makes it, this joins the front of its first
# entry and leaves the others alone. The guard (zoxide's own pattern) keeps
# re-sourcing this file into a live shell idempotent.
case ";${PROMPT_COMMAND-};" in
  *";__prompt_render;"*) : ;;
  *) PROMPT_COMMAND="__prompt_render${PROMPT_COMMAND:+;${PROMPT_COMMAND}}" ;;
esac

# The resize repaint (see __prompt_winch). PS0 and PS2 clear __PR_LIVE
# as they are expanded, without printing anything and without a fork: the
# arithmetic assigns 0 and the substring it measures is 0 characters long.
# Prepended to whatever PS0 and PS2 already are, once. A PS0 you assign
# after sourcing this file drops it, and a resize while a builtin such as
# `read` waits then sends that builtin the terminal's answer as input.
#
# PS0 also clears __bp_inside_preexec, which __prompt_render sets. It is
# bash-preexec's (WezTerm's shell integration ships it, and so do iTerm2's
# and atuin's): its DEBUG trap runs your preexec hooks before the first
# command after a prompt, and bash runs that trap before a `bind -x` key
# and a trap's action too. So Enter (__prompt_accept) and a resize would
# run them early, with the previous command's text, and leave none for
# the command itself. While the variable is set, bash-preexec's trap
# returns at once; PS0 clears it after you press Enter and before the
# command runs, where bash-preexec looks for it. Not PS2: Enter on a
# continuation line comes through __prompt_accept as well. Without
# bash-preexec, nothing reads it.
#
# The trap goes in only where WINCH has none, so one of yours stays. The
# answer is bound in every keymap, so vi mode repaints too.
__PR_LIVE=0 __PR_SEEN=0 __PR_HELD=0 __PR_STALE=0
# Columns kept clear between the left side and the right (see the fitting
# in __prompt_draw).
__PR_GAP=2
__PR_OFF='${__PR_LIVE:0:$((__PR_LIVE=0))}'
__PR_RUN='${__PR_LIVE:0:$((__PR_LIVE=0, __bp_inside_preexec=0))}'
[[ "${PS0-}" == *"$__PR_RUN"* ]] || PS0="${__PR_RUN}${PS0-}"
[[ "${PS2-}" == *"$__PR_OFF"* ]] || PS2="${__PR_OFF}${PS2-> }"

# Enter becomes a macro of two keys no keyboard sends: one runs
# __prompt_accept, the other is accept-line. Only where Enter is still
# accept-line, so a binding of yours stays, and so does this one when the
# file is sourced again. The keys start with C-x, not ESC: in vi-insert
# mode a macro's ESC can be read as "leave insert mode".
#
# All three handlers are handed $_ and ignore it: bash sets $_ to the last
# argument of whatever ran last, a key's command or a trap's included.
# Without it, `mkdir foo` and then `cd $_` would look for a directory named
# after the handler.
if [[ $- == *i* ]]; then
  for __pr_km in emacs vi-insert vi-command; do
    bind -m "$__pr_km" -x '"\e[0n": __prompt_repaint "${_-}"'
    if [[ "$(bind -m "$__pr_km" -q accept-line 2>/dev/null)" == *'"\C-m"'* ]]; then
      bind -m "$__pr_km" -x '"\C-x\C-^t": __prompt_accept "${_-}"'
      bind -m "$__pr_km" '"\C-x\C-^a": accept-line'
      bind -m "$__pr_km" '"\C-m": "\C-x\C-^t\C-x\C-^a"'
    fi
  done
  unset __pr_km
  [[ -n "$(trap -p WINCH)" ]] || trap '__prompt_winch "${_-}"' WINCH
fi
