#!/usr/bin/env bash
# ps1.bash — a git and GitHub aware bash prompt. https://github.com/roest1/PS1
#
# Source it from ~/.bashrc. Bash 5; git required; gh and jq optional.
#
# Prompt layout:
#   (base) you@host ~/path 🌍 branch 🛡️   2 staged  3 unstaged  1 untracked  🔼2 [5/5 ✅ 1d]
#   $
#
# Left side (PS1): conda env, user@host, path, repo visibility, git
#                  branch, a merge/rebase in progress, branch protection
# Right side (PROMPT_COMMAND): unmerged files, dirty state, sync, GH Actions
#
# Mid-operation the branch carries git's own state word, spelled the way
# git's contrib git-prompt.sh spells it so it reads the same everywhere:
# `main|MERGING`, `feature|REBASE 2/5`, `|CHERRY-PICKING`, `|REVERTING`,
# `|BISECTING`, `|AM`. Files left conflicted by it count as `N unmerged`.
#
# The three dirty-state counts are words rather than glyphs, and share one
# vocabulary on purpose: they answer the same question at three stages of
# the same pipeline, so `2 staged  3 unstaged  1 untracked` reads as one
# sentence where a mixed set of emoji and words read as three unrelated
# facts. Untracked counts entries, not files — see where it is rendered.
#
# Emoji reference:
#   ✅  All workflows passed        🔼  Ahead (needs push)
#   ❌  Workflow(s) failed          🔽  Behind (needs pull)
#   ⏳  Workflows running           🌍  Public repo
#   🔒  Private or internal repo    🛡️   Branch has protection rules
#
# Diverged has no glyph of its own: it renders as both arrows at once
# (🔼2 🔽3), which is unmistakable and cannot be read in the wrong order.
# When diverged, `2 conflicting` in bold red says merging those commits
# would conflict, and in how many files. Its ABSENCE means the merge is
# clean — or that the answer is still being computed, for one prompt.
#
# ─── One process per prompt ─────────────────────────────────────────
#
# Everything below is shaped by one measurement. On WSL2, a subshell fork
# costs ~200us, a fork+exec ~440us, and forking `git` ~900us. This prompt
# used to spend roughly fifty processes and ~19ms per Enter — of which
# about 1ms was git doing actual work. The cost was never the work, it
# was the forking, so the whole design is arranged to avoid it:
#
#   * ONE `git status --porcelain=v2 --branch` yields branch, staged,
#     unstaged, untracked, ahead, behind and the commit sha together. It
#     replaced six git invocations and their wc/head/awk pipelines. (It
#     is told not to look inside submodules: git spawns one more of itself
#     for each, so a repo with N of them used to cost 1+N.)
#   * PS1 reads VARIABLES (__PS1_GIT, __PS1_CONDA) that PROMPT_COMMAND
#     sets. A `$(...)` in PS1 forks on every single Enter.
#   * The right side's visible width is accumulated as the string is
#     built, so nothing shells out to sed to strip colour or to count
#     double-width emoji afterwards.
#   * The GitHub cache is read with the `read` builtin and timestamped
#     from $EPOCHSECONDS, so displaying it costs no processes at all.
#
# Keep it that way. Anything you add below runs on every prompt, and a
# `$(...)` there is not free.

# ─── Conda ──────────────────────────────────────────────────────────
# Prevent Conda from messing with the prompt colors we built
export CONDA_CHANGEPS1=false

# ─── Colors and icons: the settings ────────────────────────────────
# The public interface of this file. Set any of these BEFORE sourcing it;
# they are read once, here, so changing one later needs a re-source.
#
#   PS1_COLOR_<NAME>   a 256-colour number (0-255) or a hex colour (#rrggbb)
#   PS1_ICON_<NAME>    any string; empty hides that marker
#   PS1_ICON_<NAME>_W  the columns it occupies, when the guess below is wrong
#
# Everything else in this file -- every __name -- is internal and may change.
#
# It runs in your shell, with your options. Under `set -u` an unset
# variable is an error on every Enter, so anything that may be unset is
# read as ${name-}.
#
# Colours become real ESC bytes rather than the string "\033": building the
# prompt from actual control characters means `printf '%s'` is enough,
# where `printf '%b'` would also expand any backslash in the data printed.
#
# A value that is neither form warns once on stderr and keeps the default,
# rather than drawing garbage or silently ignoring a typo. 10# because a
# leading zero would otherwise read as octal and `08` would be an error.
__ps1_color() {  # <out var> <NAME> <default 0-255> [bold]
  local n="PS1_COLOR_$2" v sgr
  v="${!n:-$3}"
  if [[ "$v" =~ ^[0-9]{1,3}$ ]] && (( 10#$v < 256 )); then
    sgr="38;5;$((10#$v))"
  elif [[ "$v" =~ ^#?([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$ ]]; then
    sgr="38;2;$((16#${BASH_REMATCH[1]}));$((16#${BASH_REMATCH[2]}));$((16#${BASH_REMATCH[3]}))"
  else
    printf 'ps1: %s=%q is not 0-255 or #rrggbb; using %s\n' "$n" "$v" "$3" >&2
    sgr="38;5;$3"
  fi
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
# Deliberately the quietest of the three dirty-state colours. Untracked is
# the least urgent of them — green is done, red is in progress, this is
# merely not-yet-git's-problem — and it used to be rendered as ✨, the
# loudest glyph on the line, which had the emphasis exactly backwards.
__ps1_color __C_UNTRACKED UNTRACKED 180
__ps1_color __C_GH        CI        250
__ps1_color __C_WARN      WARN      214
# The unstaged red, but bold. A predicted conflict is the same colour
# family as "you have edits" because that is what it is about to become a
# problem for, and it is the loudest thing on the line because it is the
# only state here that costs an afternoon rather than a keystroke.
__ps1_color __C_CONFLICT  CONFLICT  203 bold
__C_OFF=$'\033[0m'

# 🌍 and 🔒 are East Asian Wide; 🛡 is Neutral and needs the U+FE0F
# variation selector to render as an emoji at all, so terminals draw it 2
# columns wide while wcwidth() calls it 1. That mismatch is harmless for
# the three left-side markers: they sit on the first line of a two-line
# PS1, and readline measures only the text after the last newline when it
# places the cursor. Moving any of them below the \n would make the width
# lie matter — see the __NP_ON comment below for that class of bug.
__ps1_icon __I_PUBLIC    __IW_PUBLIC    PUBLIC    "🌍"
__ps1_icon __I_PRIVATE   __IW_PRIVATE   PRIVATE   "🔒"
__ps1_icon __I_PROTECTED __IW_PROTECTED PROTECTED "🛡️"
__ps1_icon __I_AHEAD     __IW_AHEAD     AHEAD     "🔼"
__ps1_icon __I_BEHIND    __IW_BEHIND    BEHIND    "🔽"
__ps1_icon __I_CI_PASS   __IW_CI_PASS   CI_PASS   "✅"
__ps1_icon __I_CI_FAIL   __IW_CI_FAIL   CI_FAIL   "❌"
__ps1_icon __I_CI_RUN    __IW_CI_RUN    CI_RUN    "⏳"
unset -f __ps1_color __ps1_icon

# \001 and \002 are what bash's \[ and \] decode to: "readline, the bytes
# between these occupy no columns". They cannot be spelled \[ and \] in
# __PS1_GIT / __PS1_CONDA, because bash decodes backslash escapes in PS1
# *before* it expands the variables — a \[ arriving through a variable
# stays literal and readline never learns the colour is zero-width. That
# was the old bug: ~29 colour bytes counted as visible, so long command
# lines and Ctrl-R recall wrapped in the wrong place.
__NP_ON=$'\001'
__NP_OFF=$'\002'

# ─── Time helpers ───────────────────────────────────────────────────

# __relative_age <out_var> <epoch> <now_epoch>
# Formats an age as now / 2m / 1h / 3d / 2w into a variable, in pure bash.
# Pure bash on purpose: an ISO-string version wrapping two `date` execs in
# $( ) cost 1631us per prompt to produce the same string this does in
# 66us.
#
# The local is __ra_secs, not the obvious `age`, because bash locals are
# dynamically scoped: a caller doing `__relative_age age ...` would have
# `printf -v age` land on THIS function's local and vanish on return. The
# ugly prefix is what makes the out-parameter safe to name anything.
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
# protection (two more), and whether a diverged pull would conflict (up to
# 11ms of merge). All three want the same shape — show what was last known
# instantly, refresh in a detached job — so the shape lives here once.
#
# It is one place on purpose. The staleness check is easy; the corpse
# check below is not, and it was worth getting wrong once rather than
# three times.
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
# Caching it is the point: every producer used to delete its entry when it
# had nothing to say, which left nothing to be fresh by, and a GitHub repo
# with no workflows, a commit not pushed yet, a GitLab remote or a
# logged-out gh each cost a gh launch, and an API call, on every Enter.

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
# A repo deep enough to overflow that could write neither its entry nor
# its pending marker, so every Enter there launched another refresh. 200,
# not 255, because the marker and the temporary file add suffixes. The
# hash is FNV-1a, in bash so it costs no fork, at ~3ms for a 300-byte key
# — which is why each key pays it once and is remembered.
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
# The locals carry a __cg_ prefix for the reason __relative_age documents
# above: bash locals are dynamically scoped, so a plainly-named local here
# would shadow a same-named variable in the caller for the duration of the
# call. __CACHE_FIELDS is a global for the same reason — an out-parameter
# naming the caller's variable would have to dodge its own locals.
__cache_get() {
  local __cg_dir="$1" __cg_ttl="$2" __cg_key="$3" __cg_now="$4" __cg_fn="$5"
  shift 5

  [[ -n "${__CACHE_NAMES[$__cg_key]-}" ]] || __cache_name "$__cg_key"
  local __cg_file="${__cg_dir}/${__CACHE_NAMES[$__cg_key]}"
  local __cg_pending="${__cg_file}.pending"

  __cache_read "$__cg_file"
  (( __cg_now > __CACHE_EXPIRES )) || return 0

  # A pending marker whose job died — terminal closed, WSL shut down,
  # SIGKILL — used to freeze its entry permanently, because the marker was
  # only ever removed by the job that no longer existed. A trap cannot fix
  # that (SIGKILL runs no traps), so the marker carries the epoch it was
  # written at and anything too old is a corpse. Unreadable or empty
  # counts as too old: the worst case there is a duplicate refresh, where
  # the worst case of trusting it is freezing forever.
  local __cg_pend=""
  [[ -f "$__cg_pending" ]] && read -r __cg_pend < "$__cg_pending"
  case "$__cg_pend" in
    '' | *[!0-9]* | 0?*) __cg_pend=0 ;;
  esac
  (( __cg_now - __cg_pend > __CACHE_PENDING_TTL )) || return 0

  # The directory is made here, the first time a refresh is due, rather
  # than at source time, where it would fork in every shell that starts.
  # It has to exist before the marker below, or the marker cannot be
  # written and every Enter until the first refresh finishes launches
  # another one. Once per boot, since XDG_RUNTIME_DIR is a tmpfs. umask,
  # not `mkdir -m`: -m applies to the last directory only.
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
# each making its own API call, and committing invalidates instantly
# instead of showing the previous commit's verdict for up to a minute. The
# worktree is in it because a fork and its parent can sit at the same sha
# with different CI, and a key of the sha alone handed one the other's.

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
# Not a bare `gh repo view`, which this used to be. That makes gh pick a
# remote by its OWN ranking, where a remote named `upstream` outranks
# origin — so in a fork it answered for the parent repo, and the globe,
# the shield and the CI block all described a repo you were not on.
#
# `gh auth token` is a local lookup: a host with no login (gitlab.com, an
# intranet git server) is turned away before anything touches the network.
# Not asked for github.com, where a logged-out `gh api` already fails the
# same way without the network — and asking costs a ~45ms gh start.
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
# `#` starts a URL fragment — so a branch named `main#x` used to borrow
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
# One jq pass over every page (`--paginate`; the API returns 30 runs per
# page by default, so a big matrix used to read as [30/30]). A finished
# run counts as failed unless it succeeded, was skipped or was neutral:
# timed_out, cancelled, startup_failure and action_required all used to
# render as ✅. The age is the most recent run's, not whichever the API
# happened to list first, and jq converts it, so no `date` is spent.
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
# entry has expired — so reading it again, splitting it and building the
# same text again was the whole of their cost on a normal Enter: ~190us
# and ~250us, against a string comparison now. An entry still being
# fetched has no expiry yet, so the next prompt reads the file again and
# picks the answer up the moment it lands. The memo key is the worktree
# plus the branch or sha, joined by \001, which cannot occur in a ref name.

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

  # Both of these reach `(( ))` below, and an entry written by an older
  # version of this file, or a damaged one, need not have the shape this
  # one expects. A non-number fed to the arithmetic prints
  #
  #   value too great for base (error token is "08")
  #
  # into the middle of the prompt, once per Enter, until the entry is
  # rewritten. It happens at prompt time, not source time, so the CI check
  # that sourcing is silent cannot see it, and the guard has to live here.
  # Anything non-numeric is treated as absent, and so is a number with a
  # leading zero, which is all digits and still that error.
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
#   🌍 main 🛡️     public repo, branch has protection rules
#   🔒 main        private repo, no rules on this branch
#
# Both answers live on GitHub, so both are fetched exactly the way CI
# status above is: a detached job writes a cache file, and the prompt
# reads it back with the `read` builtin. Nothing here forks on the prompt
# path. A repo you have not visited in the last __GH_REPO_TTL seconds
# therefore shows its branch bare for one prompt and decorated from the
# next one, which is the same one-prompt lag the CI segment has.
#
# Cache file: visibility|protected|expires_epoch
#
# Keyed on worktree + branch, NOT on the commit sha the CI cache uses.
# Neither answer is a property of a commit — protection attaches to a
# branch NAME and visibility to the repo — so keying on the sha would
# throw away a still-correct answer on every commit and re-ask GitHub for
# it. The worktree is in the key because two worktrees of one repo can
# sit on different branches, and a submodule's visibility is its own.
__GH_REPO_CACHE_DIR="$__PS1_CACHE_ROOT/gh_repo"
__GH_REPO_TTL=300      # visibility and protection rules both change rarely

# The three markers are __I_PUBLIC, __I_PRIVATE and __I_PROTECTED, set
# with the other icons at the top of this file.

# __repo_meta_refresh <branch>
# A producer for __cache_get: prints the fields, or nothing. No visibility
# means no GitHub repo here — a non-GitHub remote, a deleted repo, an
# expired token — and printing nothing records that as a miss.
#
# Every call is checked for success, not just for output: on an error gh
# prints the error BODY to stdout, and a 404 once went into the cache as
# this repo's "visibility".
__repo_meta_refresh() {
  local branch="$1" vis prot=0 out enc

  __gh_remote "$branch" || return 0

  # Visibility belongs to the repo, protection to a branch, so visibility
  # is kept in an entry of its own, keyed by the GitHub repo: every branch,
  # worktree and clone of it shares one call per __GH_REPO_TTL, where each
  # branch used to ask again. Read and written here, in the background,
  # so the prompt still reads one entry per segment.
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
    # AND rulesets — this repo's main has no classic protection and still
    # reads true off its rulesets — so on a pushed branch it is the whole
    # answer in one call. It 404s on a branch that exists only here, and
    # for those the rulesets endpoint answers instead: it needs no admin
    # rights, and a ruleset matches a NAME rather than an existing ref.
    #
    # Only a 404 falls back. The rulesets endpoint cannot see classic
    # protection, so falling back on a rate limit or a 5xx used to cache
    # "unprotected" for a classically protected branch for five minutes.
    # Any other failure is no answer at all, retried within a minute. The
    # 404 is read off the body, which gh prints to stdout even on error.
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
    return 0
  fi

  # Nothing here depends on the clock, so the whole result is remembered,
  # and the four outputs are themselves the memory: nothing else writes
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
  return 0
}

# ─── Will the pull fight you? ───────────────────────────────────────
#
# 🔼2 🔽3 says the pull is not a fast-forward. It does not say whether
# merging those commits will conflict, which is the part that decides
# whether you deal with it now or after lunch. `git merge-tree` answers
# exactly that: it performs the merge in memory and reports the result,
# touching no working tree, no index and no branch.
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
# all. That matters: merge-tree is fast on a normal divergence (~1ms) but
# was measured at 11.66ms merging 40 commits against 40 over 400 shared
# files, and a prompt does not get to have a worst case like that. Hence
# the same background-cache shape as the two segments above.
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
  # leaves them as they are. While diverged that was a file read, a split
  # and a rebuilt string on every Enter.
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
# Forking git only to have it walk up the tree and fail costs ~700us on
# the Linux filesystem and ~1.6ms under /mnt, where every stat crosses
# drvfs. Walking the same parents in bash costs 7us in a repo and 287us
# in the worst /mnt case, so this is worth doing before the fork.
#
# It deliberately answers a slightly different question from git's, and
# is therefore only ever used to SKIP work, never to claim a repo exists.
# The two ways it disagrees, both measured against real repos:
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
# `read` builtin (22us) rather than `git remote` (716us, a fork).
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
# `read`s, no fork. This is the one state where the prompt matters most —
# mid-rebase HEAD is detached, and without it the branch reads as a bare
# sha with nothing to say why.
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
# when $PATH changes — `conda activate`, direnv, mise — which costs one
# string comparison where asking every prompt cost three `command -v`
# lookups, ~70us. A gh installed into a directory already on PATH shows
# up in the next shell.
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
# fullwidth forms, most emoji — which take two columns each, so a path or a
# branch containing them used to measure short and the right side drew
# over its end. Counting a combining mark or other zero-width character as
# one column is the opposite error and is left alone: it measures LONG,
# which costs a column of slack and never an overlap.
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
# ${s:i:1} is quadratic, which made a long path with one CJK name in it
# cost most of a millisecond. The caller also remembers the answer for as
# long as the string stays the same, so this runs once per directory.
__display_width() {
  local rest="${1//[[:ascii:]]/}" c cp lo hi mid i extra=0
  __DW=${#1}
  for (( i = 0; i < ${#rest}; i++ )); do
    c="${rest:i:1}"
    # The code point, in a UTF-8 locale. In any other, bytes, all below
    # the first wide range, so the string simply measures as it did.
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
# so every hook after it reads $? — and used to read this function's
# status rather than your last command's, which is a lie to any hook that
# shows or acts on exit codes. It hands the real one back on the way out.
#
# Everything a directory with no repo needs is done here, and __prompt_draw
# is entered only inside one. bash copies a function's whole body each time
# it is called and sets up every local before the first test, so a call
# that returned on its third line was 80us of the 150 a prompt outside a
# repo took.
__prompt_render() {
  local __pr_status=$?

  __PS1_CONDA=""
  if [[ -n "${CONDA_DEFAULT_ENV-}" ]]; then
    __PS1_CONDA="${__NP_ON}${__C_CONDA}${__NP_OFF}(${CONDA_DEFAULT_ENV})${__NP_ON}${__C_OFF}${__NP_OFF} "
  fi

  # Cleared before the git call, not after it: leaving a repo has to drop
  # the branch, and skipping the draw is the path that does it.
  __PS1_GIT=""

  # Skip the fork entirely in directories with no repo above them — see
  # __in_git_tree for why it is safe to trust a "no" here.
  __in_git_tree && __prompt_draw
  return "$__pr_status"
}

# __split_lines <text>
# Sets __LINES to the lines of <text>. One expansion, where the obvious
# `while read ...; done <<< "$text"` is a system call per BYTE: bash feeds
# a here-string through a pipe, and `read` cannot take more than one byte
# at a time from a pipe without swallowing what belongs to the next reader.
# That made the prompt slower the dirtier the tree — 600us at 30 changed
# files. Its own function so that IFS and noglob (`local -`) are both put
# back on return; noglob, or a path with a * in it would expand.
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
# `exec`, because without it this was two processes: bash forks a
# subshell for the $( ), and the subshell forked again to run git. With
# it the subshell becomes git, which saves ~300us per Enter. CI counts
# the processes a prompt starts, which is how this was found.
#
# A function of its own, with one caller, so that there is somewhere to
# stand in for git: the speed check in .github/ci/perf.bash replaces this
# with a recorded status, and used to edit the `exec` out of a copy of this
# file with sed to get the same effect. The $( ) is in here rather than
# around the call for that check's sake too — replaced, nothing forks at
# all — and because an exec outside one would replace your shell.
__git_status() {
  __GIT_STATUS=$(exec git -c diff.ignoreSubmodules=dirty --no-optional-locks \
                   status --porcelain=v2 --branch 2>/dev/null)
}

__prompt_draw() {
  local line xy ab text
  local head="" oid="" staged=0 unstaged=0 untracked=0 unmerged=0 ahead=0 behind=0
  # The upstream's NAME, not a flag. porcelain v2 hands it over for free
  # and the merge check below needs something to merge against; emptiness
  # still answers the "is there an upstream at all" question a flag did.
  local upstream=""

  __git_status || return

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
      # staged nor unstaged meaning, and it used to fall through this case
      # entirely, so a merge with conflicts in it drew nothing at all.
      'u '*)             (( ++unmerged )) ;;
    esac
  done

  # An unborn branch reports "(initial)" — a placeholder, not a sha, and
  # nothing to ask GitHub about.
  [[ "$oid" == '(initial)' ]] && oid=""
  # porcelain v2 says "(detached)" where the old prompt showed
  # `git rev-parse --short`, which picks its length by ambiguity. Seven is
  # what it returns for repos this size.
  #
  # prot_branch stays empty while detached, because what is displayed then
  # is a sha, and protection rules attach to branch names. Asking GitHub
  # whether a sha is protected is not a question it has an answer to.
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

  # First on the line and in the conflict colour: these are the files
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
  # unstaged state, and the pair reads as one idea next to "N staged"
  # where "modified" invited the question of modified-versus-what.
  if (( unstaged )); then
    text="${unstaged} unstaged"
    r_unstaged="${__C_UNSTAGED}${text}${__C_OFF}  "
    (( w_unstaged = ${#text} + 2 ))
  fi
  # Counts porcelain ENTRIES, not files. Git's default -unormal collapses
  # an untracked directory into one `?` line, so a new build/ holding 500
  # files reads as 1. That is the more useful number — it counts things
  # you would have to act on, and one .gitignore line covers that
  # directory — but it is not a file count, and nothing here should imply
  # it is. Making it a true file count means -uall, which is the untracked
  # mode that actually costs time on a large tree, spent to buy a number
  # whose only distinct behaviour is being alarming.
  if (( untracked )); then
    text="${untracked} untracked"
    r_untracked="${__C_UNTRACKED}${text}${__C_OFF}  "
    (( w_untracked = ${#text} + 2 ))
  fi
  # One segment, not two, because they are one idea and the fitting pass
  # drops them together: 🔼 alone after 🔽 was dropped would read as "you
  # are only ahead", which is a different and wrong statement. Two
  # independent ifs inside it, though, not an if/elif with a third glyph
  # for the both-at-once case — seeing 🔼 and 🔽 together IS the diverged
  # signal, and the counts cannot be read in the wrong order the way a
  # single 🔄2/3 could be.
  if (( ahead )); then
    r_sync="${__I_AHEAD}${ahead}"
    (( w_sync = ${#ahead} + __IW_AHEAD ))
  fi
  if (( behind )); then
    # ONE space between the arrows, where every other gap on this line is
    # two. Two made them read as two separate segments; they are one fact
    # about one relationship, and the tighter gap is what says so.
    [[ -n "$r_sync" ]] && { r_sync+=" "; (( ++w_sync )); }
    r_sync+="${__I_BEHIND}${behind}"
    (( w_sync += ${#behind} + __IW_BEHIND ))
  fi
  # The two-space separator every right-side segment ends with, added once
  # for the pair rather than once per arrow.
  [[ -n "$r_sync" ]] && { r_sync+="  "; (( w_sync += 2 )); }

  # The bracketed slot reports this repo's relationship with its remote.
  # Usually that is CI status; when there is nothing to have a
  # relationship WITH, it says so instead, and there is no point asking
  # GitHub about a repo GitHub has never heard of.
  #
  # Keyed on "no remote configured", NOT on "no upstream". A branch you
  # have created and not yet pushed has no upstream and is completely
  # normal — warning about that would nag on every new branch. No remote
  # at all is the condition worth surfacing: nothing here is backed up.
  #
  # The globe/lock and shield are gated on the same condition, and not
  # only to save the calls: a repo with no remote has no GitHub
  # visibility to report and no rules that could apply to it, so the
  # honest rendering of both is nothing at all.
  local r_vis="" w_vis=0 r_shield="" w_shield=0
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
  # destroys. The old guard only asked whether the right side fit the
  # TERMINAL; it never knew the left side existed, so a busy repo in a
  # 95-column window overwrote its own status line.
  #
  # $COLUMNS is maintained by bash itself (`shopt -s checkwinsize`,
  # which bash 5 defaults on), which is why this does not
  # shell out to `tput cols`. It updates on resize, so the NEXT prompt
  # after dragging the window narrower is already fitted — the one on
  # screen is not redrawn, because readline only repaints its last line.
  local cols="${COLUMNS:-80}"

  # The left side's own text is never shortened. Losing a character of
  # the path, the machine name or the conda env to make room for a status
  # glyph is a bad trade — those are how you know WHERE you are.
  #
  # Measured off PS1 itself: the part before ${__PS1_GIT} — or before its
  # first line break, for a PS1 with no branch in it — expanded by ${x@P},
  # which is bash's own prompt expansion as a parameter operator, so no
  # fork. What is invisible goes first: PS1's own \[ ... \] spans are cut
  # from the template (${x@P} drops the markers but keeps what they wrap),
  # then the \001..\002 runs that variables such as __PS1_CONDA carry.
  # One template, so neither editing PS1 nor overriding it after sourcing
  # can skew the fitting. This used to keep a copy of its own, '\u@\h \w',
  # plus a hand count for the conda prefix; before that it re-derived
  # \u \h \w by hand, which turned ${HOME}2 into ~2.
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

  # Least useful goes first. The order is deliberate and runs roughly
  # "housekeeping before warnings, warnings before identity". Dirty-state
  # counts go first — `git status` answers those on demand. Then
  # ahead/behind. Then CI, which is a fact about a commit you already
  # pushed. Then repo visibility, which is stable context you rarely need
  # reminding of. `N conflicting` outlives all of them because it is the
  # only one warning about damage you are about to do, and `N unmerged`
  # outlives that because it is damage already done. 🛡️ outlives both
  # because committing to a protected branch is a mistake you make BEFORE
  # you read a status line. The branch name is last: it is the single
  # most useful thing here, and a prompt that has lost everything else is
  # still worth having with it.
  #
  # Dropping a piece empties its r_ AND zeroes its w_, so the widths are
  # the one record of what is left and every sum below is taken from them.
  # Tracking a running total beside them is how the right side once went
  # undrawn: the total said it fit, the widths still counted the dropped
  # globe, and the final check believed the widths.
  local seg n
  local total=$(( lw + w_vis + w_branch + w_shield + w_unmerged + w_staged
                  + w_unstaged + w_untracked + w_sync + w_conflict + w_gh ))
  if (( total >= cols )); then
    for seg in untracked unstaged staged sync gh vis conflict unmerged shield branch; do
      n="w_$seg"
      (( total -= ${!n} ))
      printf -v "r_$seg" ''
      printf -v "w_$seg" 0
      (( total < cols )) && break
    done
  fi
  local w=$(( w_unmerged + w_staged + w_unstaged + w_untracked + w_sync + w_conflict + w_gh ))

  # Assembled here rather than where the branch was parsed, because
  # neither the decorations nor the fitting are known until now. The
  # emoji are deliberately OUTSIDE the \001..\002 colour markers: they
  # are visible characters and readline has to count them, where the
  # colour bytes are invisible and it must not.
  if [[ -n "$r_branch" ]]; then
    local op=""
    [[ -n "$__git_op" ]] && op="${__NP_ON}${__C_WARN}${__NP_OFF}|${__git_op}${__NP_ON}${__C_OFF}${__NP_OFF}"
    __PS1_GIT=" ${r_vis}${__NP_ON}${__C_BRANCH}${__NP_OFF}${r_branch}${__NP_ON}${__C_OFF}${__NP_OFF}${op}${r_shield}"
  fi

  # The right side ends with \r, so PS1 is drawn from column 0 of this
  # line, over whatever a command left on it by not ending its output with
  # a newline. So first, zsh's way of keeping that output without asking
  # the terminal where the cursor is: a reverse-video % and then spaces to
  # one short of the full width. From column 0 that stops in the last
  # column, and the \r and the erase that follow wipe it. From anywhere
  # else it wraps onto the next line, which leaves the output, and the %
  # that says it ended without a newline, on the line above.
  if (( w > 0 && lw + w_vis + w_branch + w_shield + w < cols )); then
    printf '\033[7m%%\033[27m%*s\r\033[K\033[%dG%s\r' $(( cols - 1 )) '' $(( cols - w )) \
      "${r_unmerged}${r_staged}${r_unstaged}${r_untracked}${r_sync}${r_conflict}${r_gh}"
  fi
  return 0
}

# PS1: left side + second line
# Branch is on the left after the path. White dollar sign.
#
# Single-quoted, so ${__PS1_CONDA} and ${__PS1_GIT} are expanded at prompt
# time rather than right now. That is safe against hostile branch names:
# bash does not re-expand the result of a parameter expansion, so a branch
# called `$(rm -rf ~)` renders as those literal characters.
#
# The colours come in through variables too, inside \[ \]: bash decodes the
# \[ \] escapes first and expands variables after, so the colour bytes land
# between the zero-width markers where readline expects them.
PS1='${__PS1_CONDA}\[${__C_HOST}\]\u@\h\[${__C_OFF}\] \[${__C_PATH}\]\w\[${__C_OFF}\]${__PS1_GIT}\n\$ '

# Prepend, do not assign. Other tools hook PROMPT_COMMAND too -- `zoxide
# init bash` adds __zoxide_hook, the only thing that teaches `z` where you
# have been -- and a plain `PROMPT_COMMAND=` would throw theirs away with no
# error, in whichever order the two were sourced. The guard (zoxide's own
# pattern) keeps re-sourcing this file into a live shell idempotent.
case ";${PROMPT_COMMAND-};" in
  *";__prompt_render;"*) : ;;
  *) PROMPT_COMMAND="__prompt_render${PROMPT_COMMAND:+;${PROMPT_COMMAND}}" ;;
esac
