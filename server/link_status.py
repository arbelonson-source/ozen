import contextlib
import errno
import html
import os
import tempfile
import time

PROBLEM_FILE = "encrypted-link-problem.txt"
PAGE_FILE = "pairing.html"
VERSION_FILE = "VERSION"
START = "<!--encrypted-link-problem-->"
END = "<!--/encrypted-link-problem-->"
CALL_FILE = "call-status.txt"
CALL_START = "<!--call-status-->"
CALL_END = "<!--/call-status-->"
LAST_FILE = "last-problem.txt"
LAST_START = "<!--last-problem-->"
LAST_END = "<!--/last-problem-->"
LOCK_WAIT_SECONDS = 5.0
LOCK_STALE_SECONDS = 30.0


def server_release(folder=os.path.dirname(os.path.abspath(__file__))):
    try:
        with open(os.path.join(folder, VERSION_FILE), encoding="utf-8-sig") as f:
            return f.read(64).strip() or "dev"
    except (OSError, UnicodeError):
        return "dev"


def reason_for(error, port):
    if isinstance(error, ImportError):
        return (f"the 'cryptography' library is missing, so port {port} can't be encrypted. Run setup again (bash setup.sh on Linux, "
                "Ozen-Home-Setup.cmd on Windows) to install it")
    if port_taken(error):
        return f"another program is already using port {port}. Close that program, then start Ozen again"
    return f"{error}. Restart Ozen; if it happens again, check the program's log"


def port_taken(error):
    return isinstance(error, OSError) and error.errno in (errno.EADDRINUSE, 10048)


def port_sentence(port):
    return f"Another program is already using port {port}. Close that program, then start Ozen again."


def sentence(reason):
    return (f"The encrypted connection couldn't start: {reason}. "
            "Phones paired to it can't connect until this is fixed.")


def block(start, end, text, colour):
    if not text:
        return ""
    return f'{start}<p role="alert" style="color:{colour}"><strong>{html.escape(text)}</strong></p>{end}\n'


def read_text(folder, name, line):
    try:
        with open(os.path.join(folder, name), encoding="utf-8") as f:
            lines = f.read().strip().splitlines()
    except OSError:
        return ""
    return lines[line].strip() if len(lines) > line else ""


def notice_block(folder):
    summary = "" if read_text(folder, LAST_FILE, 0) == "calls" else read_text(folder, CALL_FILE, 0)
    return (block(START, END, read_text(folder, PROBLEM_FILE, 0), "#b00020")
            + block(CALL_START, CALL_END, summary, "inherit")
            + block(LAST_START, LAST_END, read_text(folder, LAST_FILE, 1), "#b00020"))


def without_block(page, start=START, end=END):
    first = page.find(start)
    last = page.find(end)
    if first < 0 or last < first:
        return page
    tail = page[last + len(end):]
    return page[:first] + (tail[1:] if tail.startswith("\n") else tail)


def put_block(page, notice):
    page = without_block(without_block(page), LAST_START, LAST_END)
    page = without_block(page, CALL_START, CALL_END)
    if not notice:
        return page
    heading = page.find("</h1>")
    if heading < 0:
        return notice + page
    cut = heading + len("</h1>")
    return page[:cut] + "\n" + notice + page[cut:].lstrip("\n")


def call_notice(folder, sentence):
    try:
        path = os.path.join(folder, CALL_FILE)
        if sentence:
            atomic_write(path, sentence)
        else:
            with contextlib.suppress(FileNotFoundError):
                os.remove(path)
        refresh_page(folder)
    except (OSError, UnicodeError):
        pass


def record(folder, reason, port):
    text = sentence(reason_for(reason, port)) if isinstance(reason, BaseException) else sentence(reason)
    try:
        with open(os.path.join(folder, PROBLEM_FILE), "w", encoding="utf-8") as f:
            f.write(text + "\n")
        refresh_page(folder)
    except OSError:
        pass
    return text


def clear(folder):
    try:
        os.remove(os.path.join(folder, PROBLEM_FILE))
    except OSError:
        pass
    try:
        refresh_page(folder)
    except OSError:
        pass


def record_problem(folder, text, kind):
    try:
        with open(os.path.join(folder, LAST_FILE), "w", encoding="utf-8") as f:
            f.write(f"{kind}\n{text}\n")
        refresh_page(folder)
    except OSError:
        pass


def clear_problem(folder, *kinds, fallback=None):
    if read_text(folder, LAST_FILE, 0) not in kinds:
        return
    if fallback:
        record_problem(folder, *fallback)
        return
    try:
        os.remove(os.path.join(folder, LAST_FILE))
    except OSError:
        pass
    try:
        refresh_page(folder)
    except OSError:
        pass


@contextlib.contextmanager
def page_lock(path):
    lock = path + ".lock"
    deadline = time.monotonic() + LOCK_WAIT_SECONDS
    held = False
    while True:
        try:
            os.close(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600))
            held = True
            break
        except FileExistsError:
            with contextlib.suppress(OSError):
                if time.time() - os.stat(lock).st_mtime > LOCK_STALE_SECONDS:
                    os.remove(lock)
                    continue
        except OSError:
            break
        if time.monotonic() >= deadline:
            break
        time.sleep(0.01)
    try:
        yield
    finally:
        if held:
            with contextlib.suppress(OSError):
                os.remove(lock)


def atomic_write(path, text, mode=0o600):
    folder = os.path.dirname(os.path.abspath(path))
    fd, temp = tempfile.mkstemp(dir=folder, prefix=".pairing-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        with contextlib.suppress(OSError):
            os.chmod(temp, mode)
        os.replace(temp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.remove(temp)
        raise


def write_page(path, page, folder):
    with page_lock(path):
        atomic_write(path, put_block(page, notice_block(folder)))


def refresh_page(folder):
    path = os.path.join(folder, PAGE_FILE)
    with page_lock(path):
        if not os.path.exists(path):
            return
        with open(path, encoding="utf-8") as f:
            page = f.read()
        updated = put_block(page, notice_block(folder))
        if updated != page:
            atomic_write(path, updated, os.stat(path).st_mode & 0o777)
