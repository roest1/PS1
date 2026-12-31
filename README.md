# PS1

A bash prompt that knows about git and GitHub, in one file, with no framework or plugin
manager. It costs one process per prompt.

![A terminal in a repo, on a branch with an open pull request. As a file is edited, another created, both staged, committed and pushed, the right side of the prompt changes from unstaged and untracked to staged, then one commit to push, then CI running and passed, and the pull request number turns from yellow to green](images/demo.gif)

The right side follows the work: edits, a commit, a push, CI, then an approval. The clips on
this page are real WezTerm, with a stand-in for GitHub.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/roest1/PS1/main/ps1.bash -o ~/.bash_prompt
echo '[ -f ~/.bash_prompt ] && source ~/.bash_prompt' >> ~/.bashrc
exec bash
```

To update, run the first line again. To uninstall, delete the line the second command added
to `~/.bashrc`, then:

```sh
rm ~/.bash_prompt
rm -rf "${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/ps1"   # its caches
exec bash
```

For the GitHub markers and CI status, also install
`gh` and `jq` and run `gh auth login`; see [Requirements](#requirements).

## What it shows

![Five prompts, each under a comment saying what it shows: a pull that would conflict, a failed check and a pull request with changes requested; a rebase stopped on that conflict; a conda env with staged, unstaged and untracked files and a draft pull request; a repo with no origin; and a reverse-video % after output with no final newline](images/demo.png)

The right side lists only what is true right now:

| | |
|---|---|
| 🌎 / 🔒 | public / private repo |
| 🛡️ | branch has protection rules |
| `#217` | the branch's open pull request, as a link (Ctrl+click), colored by review state: yellow pending, green approved, red changes requested, grey draft |
| 🔼1&nbsp;🔽1 | commits to push / to pull; both at once means diverged |
| `1 conflicting` | that pull would conflict, in 1 file |
| `main\|REBASE 1/1` | a merge, rebase, cherry-pick, revert, bisect or `git am` in progress, in git's own words |
| `1 unmerged` | files that operation left conflicted |
| `[3/4 ❌ 25m]` | GitHub Actions for this commit: 3 of 4 checks passed, the last finished 25m ago |
| a reverse-video `%` | that command's output had no final newline; the prompt starts below it rather than over it, as in zsh |
| `(base)` | active conda env, before `user@host` |

A submodule counts as changed when its commit changes, not for edits inside it.

### Resizing

![The same terminal window with its right edge dragged in and out, then its top corner in a circle. The prompt being typed at stays one line: its right side moves with the edge and drops segments as the window narrows, and they return as it widens](images/resize.gif)

Resize the window at a prompt and the prompt on screen is fitted again to the new width, what
you have typed included. When the window is too narrow, the right side drops segments in
priority order rather than overwrite the left. A drag reversed within one frame can still
clear a line of output, and a drag on a fast display can still leave some old prompts behind.
Press Enter and the prompt you leave keeps only its left side, as with zsh's
`TRANSIENT_RPROMPT`, so old prompts stay on one line when the window narrows.

## Colors and icons

Set any of these **before** the `source` line in `~/.bashrc`. They are read once, when the
file is sourced, so open a new shell (or `exec bash`) after changing one.

```sh
PS1_COLOR_BRANCH=208          # a 256-color number (0-255) ...
PS1_COLOR_HOST='#9ccfd8'      # ... or a hex color, for a terminal with true color
PS1_ICON_PROTECTED=''         # empty hides that marker
PS1_ICON_AHEAD='↑' PS1_ICON_AHEAD_W=1
[ -f ~/.bash_prompt ] && source ~/.bash_prompt
```

| Color | Default | Paints |
|---|---|---|
| `PS1_COLOR_HOST` | 75 | `user@host` |
| `PS1_COLOR_PATH` | 110 | the working directory |
| `PS1_COLOR_CONDA` | 141 | `(env)` |
| `PS1_COLOR_BRANCH` | 215 | the branch |
| `PS1_COLOR_STAGED` | 150 | `N staged` |
| `PS1_COLOR_UNSTAGED` | 203 | `N unstaged` |
| `PS1_COLOR_UNTRACKED` | 180 | `N untracked` |
| `PS1_COLOR_CONFLICT` | 203, bold | `N conflicting`, `N unmerged` |
| `PS1_COLOR_WARN` | 214 | `[no origin]`, `\|MERGING` and the other operation words |
| `PS1_COLOR_CI` | 250 | the `[3/4 ❌ 25m]` block |
| `PS1_COLOR_PR_PENDING` | `#ffc107` | `#217` awaiting review (Claude Code's own PR badge yellow) |
| `PS1_COLOR_PR_APPROVED` | 150 | `#217` approved |
| `PS1_COLOR_PR_CHANGES` | 203 | `#217` with changes requested |
| `PS1_COLOR_PR_DRAFT` | 242 | `#217` as a draft |

| Icon | Default | Means |
|---|---|---|
| `PS1_ICON_PUBLIC` / `PS1_ICON_PRIVATE` | 🌎 / 🔒 | repo visibility |
| `PS1_ICON_PROTECTED` | 🛡️ | branch has protection rules |
| `PS1_ICON_AHEAD` / `PS1_ICON_BEHIND` | 🔼 / 🔽 | commits to push / to pull |
| `PS1_ICON_CI_PASS` / `_FAIL` / `_RUN` | ✅ / ❌ / ⏳ | GitHub Actions state |
| `PS1_ICON_PR` | `#` | before the pull request's number; empty hides the number |

**Widths.** The right side is aligned by counting columns, and bash cannot ask the terminal
how wide a glyph is. Plain ASCII counts its own length; anything else is assumed to be one
double-width emoji. Nerd Font and Material icons are usually one column wide, so give them
`PS1_ICON_<NAME>_W=1`, or the right side lands a column off.

**Emoji need a color emoji font in the terminal you look through**, which is the machine
running the terminal, not the one running the shell: over ssh, your laptop draws them.
WezTerm bundles one and Fedora Workstation installs Noto Color Emoji, so usually there is
nothing to do. Icon fonts (Nerd Fonts, Material) must be installed where the terminal runs,
or their glyphs show as boxes.

A bad color value prints one warning when the file is sourced and keeps the default.
Everything named `__something` in `ps1.bash` is internal and may change; the `PS1_*`
variables above are the interface.

### Inside roest1/dotfiles

There PS1 is a pinned submodule, and the same variables apply. Put them in `~/.bash_local`,
which dotfiles' bashrc loads before the prompt.

## Requirements

| Needs | For | Without it |
|---|---|---|
| bash 5, `git` | everything | — |
| `gh`, **logged in** (`gh auth login`) | 🌎 / 🔒 / 🛡️ | those parts are simply not drawn |
| the same, plus `jq` | the `[3/4 ❌ 25m]` block and `#217` | they are simply not drawn |
| a terminal that opens OSC 8 links (WezTerm, Kitty, iTerm2, GNOME Terminal) | clicking `#217` | the number shows, unlinked |
| a color emoji font in the terminal | the emoji | boxes instead of emoji |

CI runs on Fedora 45 and AlmaLinux 9 and 10 (for RHEL). Resizing was also checked by hand in
WezTerm and in VTE, the terminal widget of GNOME Terminal and Ptyxis.

`gh` answers nothing without a login, even for a public repo, so on a fresh machine the
prompt shows only `user@host path branch` until you log in. On Fedora:
`sudo dnf install gh jq && gh auth login`. `GH_PROMPT=0` before sourcing turns the GitHub
parts off on purpose.

**What appears, and when.** The right side lists only what is true: a clean, up-to-date
clone has no `staged`/`untracked`/🔼 to show, so it is blank apart from the CI block.
GitHub's answers are fetched in the background and arrive **one prompt later**: `cd` into a
repo, press Enter once, and the markers and CI status appear.

## How it stays fast

Anything that needs the network or a real merge is read from a cache that a detached job
refreshes, so pressing Enter never waits on GitHub. "GitHub had no answer" is cached too,
for a minute, so a repo with no workflows or a commit not pushed yet does not cost an API
call per Enter. Inside a repo, one
`git status --porcelain=v2 --branch` answers everything else; outside one, nothing forks.
The caches live in `$XDG_RUNTIME_DIR/ps1` (or `~/.cache/ps1`), private to you.
The comments in [`ps1.bash`](ps1.bash) explain each choice. For how bash builds a prompt in the first
place, and which of your system's files set what, see
[How your prompt is built](docs/how-your-prompt-is-built.md).

**What it costs.** `git status` dominates. Measured on an Intel i7-14700KF desktop
(Fedora 45, the default balanced power profile), the median of three runs in one sitting;
expect different numbers on your machine:

| Where | Per Enter | Of which `git status` |
|---|---|---|
| outside any repo | 0.1 ms | — (not run) |
| this repo | 5.4 ms | 4.4 ms (81%) |

The rest, about 1 ms, is bash reading the caches and building the line. It grows by
roughly 0.01 ms for each changed file. `git status` grows with tracked files and untracked
directories. It skips edits inside submodules, which would cost one more `git` for each.

**Against the alternatives**, the whole prompt per Enter in this repo. Every row includes
Fedora's stock setup, because it stays when you install a prompt. WezTerm's shell
integration, which its package adds to every shell and is not part of Fedora, was turned off
(`WEZTERM_SHELL_SKIP_ALL=1`). Most of the stock 2.0 ms is
systemd's terminal hook (see [How your prompt is built](docs/how-your-prompt-is-built.md)).

| Prompt | Per Enter |
|---|---|
| Fedora's stock prompt, no git information | 2.0 ms |
| **+ ps1.bash**: branch, dirty state, ahead/behind, conflicts, GitHub | **8.4 ms** |
| + git's own `__git_ps1`, branch only | 10.0 ms |
| + `__git_ps1` with dirty, untracked and upstream | 28.0 ms |

To measure your own, from the directory you care about:

```sh
./time-prompt.sh                 # from a clone; or, installed with curl:
bash <(curl -fsSL https://raw.githubusercontent.com/roest1/PS1/main/time-prompt.sh)
./time-prompt.sh --compare       # also: your stock prompt, and git's __git_ps1
```

It times the function bash runs on every Enter, then `git status` alone. `--compare` times
whole prompts in a clean shell set up the way a new account on your machine starts.

## License

[MIT](LICENSE).
