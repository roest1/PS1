#!/usr/bin/env python3
"""resize.py <ps1.bash>

Checks the resize repaint and the Enter handler in a real interactive bash,
in a pseudo-terminal this script resizes and answers like a terminal would.

No terminal is emulated, so this cannot say what the screen ends up showing:
it checks the bytes the prompt writes, which decide that. Each check waits
for an expected sequence and fails after a few seconds without it, so the
whole file takes a few seconds when it passes.

The repo has one untracked file and no remote, so the right side is
"1 untracked  [no origin]", 24 columns, and the top line is cols - 1 wide.
"""
import fcntl, os, pty, re, select, shutil, signal, struct, subprocess, sys, tempfile, termios, time

ps1 = os.path.abspath(sys.argv[1])
tmp = tempfile.mkdtemp()
repo = os.path.join(tmp, "repo")
subprocess.run(["git", "init", "-q", repo], check=True)
subprocess.run(["git", "-C", repo, "symbolic-ref", "HEAD", "refs/heads/main"], check=True)  # git before 2.28 has no -b
open(os.path.join(repo, "notes.txt"), "w").close()
# The end of the prompt: $, or # as root (in a CI container), in color.
PROMPT = rb"[$#]\x1b\[0m "
RIGHT_W = len("1 untracked  [no origin]")
failed = 0

env = {"PATH": os.environ["PATH"], "TERM": "xterm", "LANG": "C.UTF-8", "HOME": tmp,
       "XDG_RUNTIME_DIR": tmp, "GIT_CONFIG_GLOBAL": "/dev/null"}
rc = os.path.join(tmp, "rc")
with open(rc, "w") as f:
    # Colors and an OSC 133 mark, as WezTerm's shell integration adds, in
    # \\[ \\]: they take no columns.
    f.write(f"source '{ps1}'\nPS1='\\[\\e[1m\\]user@host\\[\\e[0m\\] \\w${{__PS1_GIT}}\\n"
            f"\\[\\e[32m\\]\\$\\[\\e[0m\\] \\[\\e]133;B\\a\\]'\ncd '{repo}'\n")
    # A stand-in for bash-preexec's DEBUG trap, with its guard: it marks
    # each command it would run your preexec hooks for. Handed $_, as the
    # real one is, so that it leaves $_ alone.
    f.write("pre() { (( ${__bp_inside_preexec:-0} > 0 )) || printf '<pre:%s>' \"$BASH_COMMAND\"; }\n"
            "trap 'pre \"$_\"' DEBUG\n")

pid, fd = pty.fork()
if pid == 0:
    os.execve(shutil.which("bash"), ["bash", "--noprofile", "--rcfile", rc, "-i"], env)


width = 0


def size(cols):
    global width
    width = cols
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, cols, 0, 0))


buf = b""


def expect(pattern, timeout=5.0):
    """Reads until <pattern> (a regex on bytes) has appeared, and returns
    everything up to and including it; None after <timeout>."""
    global buf
    end = time.time() + timeout
    while True:
        m = re.search(pattern, buf, re.S)
        if m:
            out, buf = buf[:m.end()], buf[m.end():]
            return out
        left = end - time.time()
        if left <= 0:
            return None
        r, _, _ = select.select([fd], [], [], left)
        if r:
            try:
                buf += os.read(fd, 65536)
            except OSError:
                return None


def quiet(seconds=0.4):
    """Everything written in the next <seconds>."""
    global buf
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], max(0, end - time.time()))
        if r:
            buf += os.read(fd, 65536)
    out, buf = buf, b""
    return out


def check(name, ok, got=b""):
    global failed
    print(("ok    " if ok else "FAIL  ") + name)
    if not ok:
        failed += 1
        print("      wrote: " + repr(got)[:600])


def answer(row=20, cols=None, after=None):
    """Answers the status report (DSR 5), then the cursor position the
    repaint asks for (DSR 6), from the right edge: row <row> of 24, room
    above for any top line here unless <row> is small, and the last column,
    the window's width unless <cols> says otherwise. True if both were
    asked. The repaint asks for the position again once it has drawn, unless
    it leaves the top line for later (row 2 here): that gets the same
    answer, or the width <after>."""
    if expect(rb"\x1b\[5n") is None:
        return False
    os.write(fd, b"\x1b[0n")
    if expect(rb"\x1b\[999C\x1b\[6n") is None:
        return False
    cols = width if cols is None else cols
    os.write(fd, b"\x1b[%d;%dR" % (row, cols))
    if row > 2:
        os.write(fd, b"\x1b[%d;%dR" % (row, after or cols))
    return True


def prompt():
    return expect(PROMPT)


def esc(s):
    return re.escape(s.encode())


size(120)
check("draws a prompt", expect(PROMPT, 20) is not None, buf)  # a cold start can be slow
quiet()

# A resize at the prompt asks the terminal for a status report; its answer
# makes readline run the repaint. It goes up to the top line, clears to the
# end of the screen and draws the line for the new width. Narrower, the top
# line wrapped onto two rows: up two.
os.write(fd, b"echo typed")
quiet()
size(90)
check("narrower: asks the terminal, and where the cursor is", answer(), buf)
out = expect(esc(f"\x1b[2A\r\x1b[J\x1b[?7l\x1b[{90 - RIGHT_W}G") + rb".*1 untracked.*\x1bE")
check("narrower: repaints two rows up, at the new width", out is not None, buf)
check("bash-preexec does not see the resize", out is not None and b"<pre:" not in out, out or buf)
quiet()

# Wider, on one row: up one.
size(120)
check("wider: asks the terminal", answer(), buf)
out = quiet()
check("wider: repaints one row up, at the new width",
      (f"\x1b[1A\r\x1b[J\x1b[?7l\x1b[{120 - RIGHT_W}G").encode() in out, out)

# Narrower than the left side, "user@host ~/repo" (16 columns): the line
# drawn at 120 now takes ten rows, and the new one, without the branch or
# the right side, takes two. The terminal wraps it; nothing is deleted.
size(13)
answer()
out = quiet()
check("narrower than the left side: up ten, the left side alone",
      b"\x1b[10A\r\x1b[J" in out and b"user@host\x1b[0m ~/repo\r" in out and b"untracked" not in out, out)
size(120)
answer()
out = quiet()
check("and back: up one, from the left side's 16 columns",
      (f"\x1b[1A\r\x1b[J\x1b[?7l\x1b[{120 - RIGHT_W}G").encode() in out, out)

# Narrower and shorter at once: the top line, drawn at 120, takes four rows
# at 30, but the cursor is on the second row of the screen, so the rest is
# above it. The repaint moves only the input, and leaves the top line for
# the next resize that can reach it, which goes up the whole way.
size(30)
answer(2)
out = quiet()
check("top line above the screen: leaves it for later",
      b"\r\x1b[J" in out and b"user@host" not in out and re.search(rb"\x1b\[\d+A", out) is None, out)
size(120)
answer()
out = quiet()
check("and taller again: repaints it",
      (f"\x1b[1A\r\x1b[J\x1b[?7l\x1b[{120 - RIGHT_W}G").encode() in out, out)

# A window one column wide, which readline takes to be 80: $COLUMNS is not
# the width the terminal answers with. Nothing is drawn; the next resize
# repaints.
os.write(fd, b"\x1b[0n")
expect(rb"\x1b\[999C\x1b\[6n"); os.write(fd, b"\x1b[20;1R")
out = quiet()
check("the shell has the wrong width: draws nothing",
      b"\x1b[J" not in out and b"user@host" not in out and re.search(rb"\x1b\[\d+[AB]", out) is None, out)
size(90)
answer()
out = quiet()
check("and the next resize repaints",
      (f"\x1b[2A\r\x1b[J\x1b[?7l\x1b[{90 - RIGHT_W}G").encode() in out, out)
size(120)
answer(); quiet()

# Fast live drag (e.g. Wayland high-refresh resize): many queued \e[0n
# replies arrive before \e[ROW;COLR (>64 bytes) and must not truncate the
# read or leak \e[ROW;COLR into readline.
size(100)
expect(rb"\x1b\[5n")
os.write(fd, b"\x1b[0n")
expect(rb"\x1b\[999C\x1b\[6n")
os.write(fd, b"\x1b[0n" * 20 + b"\x1b[20;100R" * 2)
out = quiet()
check("burst of >64 bytes of \\e[0n before DSR 6: repaints cleanly without leaking",
      (f"\x1b[2A\r\x1b[J\x1b[?7l\x1b[{100 - RIGHT_W}G").encode() in out and b"20;100R" not in out, out)

# Swallowed resize while in flight: DSR 6 reports a newer width (95 != 100)
# after eating a queued \e[0n, and goes on doing so. The handler must re-ask
# with \e[5n so the final width still repaints once $COLUMNS catches up, or,
# where bash takes the terminal's word for the width (5.2), draw for it.
os.write(fd, b"\x1b[0n")
expect(rb"\x1b\[999C\x1b\[6n")
os.write(fd, b"\x1b[0n" + b"\x1b[20;95R" * 3)
check("swallowed \\e[0n with newer width: re-asks with \\e[5n, or draws for it",
      expect(rb"\x1b\[5n|" + esc(f"\x1b[?7l\x1b[{95 - RIGHT_W}G")) is not None, buf)
quiet()
size(95)
os.write(fd, b"\x1b[0n")
expect(rb"\x1b\[999C\x1b\[6n"); os.write(fd, b"\x1b[20;95R" * 2)
out = quiet()
check("swallowed \\e[0n follow-up repaints at the final width",   # one row up where it is drawn for it already
      re.search(rb"\x1b\[[12]A" + esc(f"\r\x1b[J\x1b[?7l\x1b[{95 - RIGHT_W}G"), out) is not None, out)
size(120)
answer(); quiet()

# The window changes while the repaint waits for its answer. readline never
# hears of it, so the repaint has to read the new width itself.
size(100)
expect(rb"\x1b\[5n")
os.write(fd, b"\x1b[0n")
expect(rb"\x1b\[999C\x1b\[6n")
size(90)
os.write(fd, b"\x1b[20;90R" * 3)
out = quiet()
check("resized during a repaint: repaints at the last width",
      f"\r\x1b[J\x1b[?7l\x1b[{90 - RIGHT_W}G".encode() in out, out)
size(120)
answer(); quiet()

# The window is 40 wide by the time the line is drawn for 100. The old line,
# 119 wide, takes three rows there and two were cleared, so one of its rows,
# 40 wide, is left; and the new line, with wrapping off, is 40 wide too, not
# 99. At 30 the 80 take three rows, and the repaint goes up them all.
size(100)
answer(after=40)
quiet()
size(30)
answer()
out = quiet()
check("narrowed while drawing: goes up the rows it left, and those the line took",
      b"\x1b[3A\r\x1b[J" in out, out)
size(120)
answer(); quiet()

# Input that wraps at the old width and not at the new one: readline drew it
# a row too high, over the top line. The top line is drawn where the input
# starts, and the input below it.
size(90)
answer(); quiet()
os.write(fd, b"\x15echo " + b"w" * 95)                  # C-u, then 102 columns with "$ "
quiet()
size(120)
answer()
out = quiet()
check("wider, input unwraps: draws the top line where the input starts",
      (f"\r\x1b[J\x1b[?7l\x1b[{120 - RIGHT_W}G").encode() in out and re.search(rb"\x1b\[\d+A", out) is None, out)

# Input on four rows at 30 columns, on one at 120: readline draws it three
# rows up, two above the top line, over your output. The top line is two
# rows down; the repaint starts there and leaves the output above it.
size(30)
answer(); quiet()
os.write(fd, b"\x15echo " + b"w" * 93)                  # 100 columns with "$ "
quiet()
size(120)
answer()
out = quiet()
check("wider, input took more rows than the top line: down to it",
      (f"\x1b[2B\r\x1b[J\x1b[?7l\x1b[{120 - RIGHT_W}G").encode() in out, out)

# Enter erases the right side of the prompt it leaves, on the row above.
os.write(fd, b"\x15echo done\r")
out = expect(rb"done\r\n")
check("Enter erases the right side first",
      out is not None and (f"\x1b[A\x1b[{120 - RIGHT_W}G\x1b[K\r\x1b[B").encode() in out, out or buf)
pre = expect(rb"<pre:echo done>", 3)
check("bash-preexec sees the command, not the prompt's Enter handler",
      pre is not None and b"<pre:__prompt" not in (out or b"") + pre, (out or b"") + (pre or buf))
prompt(); quiet()

# $_ is the last argument of your last command, as in `mkdir foo`, then
# `cd $_`. Enter and a resize each run a handler in between.
os.write(fd, b"echo one two\r")
prompt(); quiet()
os.write(fd, b'echo "last=$_"\r')
check("Enter leaves $_ alone", expect(rb"last=two\r\n", 3) is not None, buf)
prompt(); quiet()
os.write(fd, b"echo one two\r")
prompt(); quiet()
size(110)
answer(); quiet()
os.write(fd, b'echo "last=$_"\r')
check("a resize leaves $_ alone", expect(rb"last=two\r\n", 3) is not None, buf)
prompt(); quiet()

# Not at a prompt: no question to the terminal, whose answer would be input
# to the command. And $COLUMNS still follows the window.
os.write(fd, b"read v\r")
quiet()
size(100)
out = quiet()
check("read waiting: no question", b"\x1b[5n" not in out, out)
os.write(fd, b"hi\recho \"cols=$COLUMNS\"\r")
check("read waiting: $COLUMNS follows the window", expect(rb"cols=100") is not None, buf)
prompt(); quiet()

# A continuation line: the top line is out of reach.
os.write(fd, b'echo "a\r')
quiet()
size(110)
out = quiet()
check("continuation line: no question", b"\x1b[5n" not in out, out)
os.write(fd, b'b"\r')
prompt(); quiet()

os.kill(pid, signal.SIGKILL)
shutil.rmtree(tmp, ignore_errors=True)
sys.exit(1 if failed else 0)
