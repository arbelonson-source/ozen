"""Own the private Asterisk until Ozen closes its pipe, even on a crash."""

import fcntl
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys


def stop_leftover(record, exe):
    if not record.exists():
        return
    pid, started, directory = json.loads(record.read_text())
    proc = Path(f"/proc/{pid}")
    root = Path(directory)
    try:
        fd = os.pidfd_open(pid)
    except ProcessLookupError:
        return
    try:
        args = (proc / "cmdline").read_bytes().split(b"\0")
        if (
            proc.stat().st_uid == root.stat().st_uid == os.getuid()
            and not root.is_symlink()
            and not root.stat().st_mode & 0o077
            and root.name.startswith("ozen-line-")
            and (proc / "exe").samefile(exe)
            and (proc / "stat").read_text().split()[21] == started
            and args == [os.fsencode(exe), b"-C", os.fsencode(root / "asterisk.conf"), b"-fn", b""]
        ):
            signal.pidfd_send_signal(fd, signal.SIGTERM)
            if not select.select([fd], [], [], 3)[0]:
                signal.pidfd_send_signal(fd, signal.SIGKILL)
    except (FileNotFoundError, ProcessLookupError):
        pass
    finally:
        os.close(fd)


def guard(exe, flag, config):
    state = Path.home() / ".ozen-calls"
    record = state / "asterisk.json"
    with (state / "asterisk.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("OZEN_LINE_BUSY", flush=True)
            return
        stop_leftover(record, exe)
        args = [exe, flag, config]
        child = subprocess.Popen([*args, "-fn"], stdin=subprocess.DEVNULL)
        try:
            started = Path(f"/proc/{child.pid}/stat").read_text().split()[21]
            record.write_text(json.dumps([child.pid, started, os.getcwd()]))
            while child.poll() is None:
                if select.select([sys.stdin], [], [], 0.2)[0]:
                    try:
                        subprocess.run(
                            [*args, "-rx", "channel request hangup all"],
                            stdout=subprocess.DEVNULL, timeout=1,
                        )
                    except subprocess.TimeoutExpired:
                        pass
                    break
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=2)
            record.unlink(missing_ok=True)


if __name__ == "__main__":
    os.umask(0o077)
    guard(*sys.argv[1:])
