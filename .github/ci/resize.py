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
subprocess.run(["git", "init", "-q", "-b", "main", repo], check=True)
open(os.path.join(repo, "notes.txt"), "w").close()
# The end of the prompt: $, or # as root (in a CI container).
PROMPT = rb"[$#] "
RIGHT_W = len("1 untracked  [no origin]")
failed = 0

env = {"PATH": os.environ["PATH"], "TERM": "xterm", "LANG": "C.UTF-8", "HOME": tmp,
       "XDG_RUNTIME_DIR": tmp, "GIT_CONFIG_GLOBAL": "/dev/null"}
rc = os.path.join(tmp, "rc")
with open(rc, "w") as f:
    f.write(f"source '{ps1}'\nPS1='user@host \\w${{__PS1_GIT}}\\n\\$ '\ncd '{repo}'\n")

pid, fd = pty.fork()
if pid == 0:
    os.execve(shutil.which("bash"), ["bash", "--noprofile", "--rcfile", rc, "-i"], env)


def size(cols):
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
    while (left := end - time.time()) > 0:
        r, _, _ = select.select([fd], [], [], left)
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


def prompt():
    return expect(PROMPT)


def esc(s):
    return re.escape(s.encode())


size(120)
check("draws a prompt", expect(PROMPT, 20) is not None, buf)  # a cold start can be slow
quiet()

# A resize at the prompt asks the terminal for a status report; its answer
# makes readline run the repaint. Narrower, the top line wrapped onto two
# rows: up two, fitted to the new width, and the extra row deleted.
os.write(fd, b"echo typed")
quiet()
size(90)
out = expect(rb"\x1b\[5n")
check("narrower: asks the terminal", out is not None, buf)
os.write(fd, b"\x1b[0n")
out = expect(esc(f"\x1b[2A\r\x1b[K\x1b[{90 - RIGHT_W}G") + rb".*1 untracked.*\x1b\[B\x1b\[1M")
check("narrower: repaints two rows up, at the new width", out is not None, buf)
quiet()

# Wider, on one row: up one, nothing to delete.
size(120)
check("wider: asks the terminal", expect(rb"\x1b\[5n") is not None, buf)
os.write(fd, b"\x1b[0n")
out = quiet()
check("wider: repaints one row up, at the new width",
      (f"\x1b[1A\r\x1b[K\x1b[{120 - RIGHT_W}G").encode() in out and b"M" not in out.split(b"untracked")[-1], out)

# Input that wraps at the old width and not at the new one: readline drew it
# a row too high, over the top line. A row is inserted for the top line.
size(90)
expect(rb"\x1b\[5n"); os.write(fd, b"\x1b[0n"); quiet()
os.write(fd, b"\x15echo " + b"w" * 95)                  # C-u, then 102 columns with "$ "
quiet()
size(120)
expect(rb"\x1b\[5n"); os.write(fd, b"\x1b[0n")
out = quiet()
check("wider, input unwraps: inserts a row for the top line", b"\r\x1b[L" in out, out)

# Enter erases the right side of the prompt it leaves, on the row above.
os.write(fd, b"\x15echo done\r")
out = expect(rb"done\r\n")
check("Enter erases the right side first",
      out is not None and (f"\x1b[A\x1b[{120 - RIGHT_W}G\x1b[K\r\x1b[B").encode() in out, out or buf)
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
