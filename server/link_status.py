import errno
import html
import os

PROBLEM_FILE = "encrypted-link-problem.txt"
PAGE_FILE = "pairing.html"
VERSION_FILE = "VERSION"
START = "<!--encrypted-link-problem-->"
END = "<!--/encrypted-link-problem-->"
LAST_FILE = "last-problem.txt"
LAST_START = "<!--last-problem-->"
LAST_END = "<!--/last-problem-->"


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
    return (block(START, END, read_text(folder, PROBLEM_FILE, 0), "#b00020")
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
    if not notice:
        return page
    heading = page.find("</h1>")
    if heading < 0:
        return notice + page
    cut = heading + len("</h1>")
    return page[:cut] + "\n" + notice + page[cut:].lstrip("\n")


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


def clear_problem(folder, *kinds):
    if read_text(folder, LAST_FILE, 0) not in kinds:
        return
    try:
        os.remove(os.path.join(folder, LAST_FILE))
    except OSError:
        pass
    try:
        refresh_page(folder)
    except OSError:
        pass


def refresh_page(folder):
    path = os.path.join(folder, PAGE_FILE)
    if not os.path.exists(path):
        return
    with open(path, encoding="utf-8") as f:
        page = f.read()
    updated = put_block(page, notice_block(folder))
    if updated != page:
        mode = os.stat(path).st_mode & 0o777
        with open(path, "w", encoding="utf-8") as f:
            f.write(updated)
        os.chmod(path, mode)
