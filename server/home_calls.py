"""Private settings and lifetime of incoming telephone calls."""

import argparse
import asyncio
import getpass
import json
import logging
import os
from pathlib import Path
import socket
import ssl
import sys
import platform
import stat
import time
import warnings

import link_status
from line_check import BRIDGE_AUDIO, READY, LineCheck

log = logging.getLogger("ozen")
PRIVATE = "Use the account that runs Ozen. Keep the calls folder private (700) and its files private (600)."
OFF = "The phone line is off."


def folder():
    return Path.home() / ".ozen-calls"


def private(path, directory=False):
    root = Path(__file__).resolve().parents[1]
    if (root / ".git").exists() and root in path.resolve().parents:
        raise PermissionError
    info = path.lstat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if (not expected(info.st_mode) or not hasattr(os, "getuid")
            or info.st_uid != os.getuid() or info.st_mode & 0o077):
        raise PermissionError
    if not directory:
        return path.read_bytes()


def install_help(system, distro=""):
    if system != "linux":
        return "Phone lines need Linux. Windows is not supported yet."
    command = {
        "arch": "use the AUR asterisk package with makepkg -si after reviewing its build files",
        "fedora": "run sudo dnf install asterisk asterisk-pjsip",
    }.get(distro, "run sudo apt install asterisk if available, or use Ubuntu 24.04")
    return "Asterisk is missing. Ask the person managing this computer to " + command + "."


class LineError(Exception):
    def __init__(self, message, pause=0):
        super().__init__(message)
        self.pause = pause


def explain(error):
    if isinstance(error, FileNotFoundError):
        return install_help(sys.platform, platform.freedesktop_os_release().get("ID", "") if sys.platform == "linux" else "")
    if isinstance(error, LineError):
        return str(error)
    if isinstance(error, PermissionError):
        return PRIVATE
    if isinstance(error, ssl.SSLError):
        return "A secure connection failed. Check the server name, TLS port and computer clock."
    if isinstance(error, socket.gaierror):
        return "Cannot find the phone company. Check the server name and internet connection."
    if isinstance(error, OSError):
        return "The phone company did not answer. Check the internet connection and TLS port."
    if isinstance(error, ImportError):
        return "Run Ozen setup again to install the files for calls."
    return "Check the server name, port, user name and password."


async def sign_in(settings, hub, notify=None):
    from phone_line import PhoneLine
    if sys.platform != "linux":
        raise LineError(install_help(sys.platform))
    host, _, port = settings["server"].partition(":")
    port = int(port or 5061)
    if not host or not 1 <= port <= 65535:
        raise ValueError
    loop = asyncio.get_running_loop()
    addresses = await loop.getaddrinfo(host, port, family=socket.AF_INET, type=socket.SOCK_STREAM)
    line = PhoneLine(addresses[0][4], settings["user"], host, settings["password"], hub,
                     tls=True, note_problem=notify or (lambda *_: None))
    try:
        try:
            await line.start()
        except ValueError as error:
            raise LineError(str(error)) from None
        await line.login.wait()
        if line.valid_until <= loop.time():
            raise LineError(line.status["message"], line.quiet_seconds() if line.refused else 0)
        return line
    except BaseException:
        await line.close()
        raise


async def setup():
    if sys.platform != "linux":
        print(install_help(sys.platform))
        return False
    try:
        folder().mkdir(mode=0o700, exist_ok=True)
        private(folder(), directory=True)
        server = input("Phone company server (name or name:port): ").strip()
        user = input("User name: ").strip()
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)
            password = getpass.getpass("Password (hidden): ")
        settings = dict(server=server, user=user, password=password)
        line = await asyncio.wait_for(sign_in(settings, None), 30)
        await line.close()
    except (getpass.GetPassWarning, EOFError):
        print("Run setup in a terminal so the password can stay hidden.")
        return False
    except Exception as error:
        print(explain(error))
        return False
    try:
        link_status.atomic_write(folder() / "line.json", json.dumps(settings))
    except OSError:
        print("Signed in but could not save the settings. Check the folder and free disk space.")
        return False
    print("Signed in. Restart Ozen on this computer to take calls.")
    return True


def summary(status):
    line = f"signed in ({BRIDGE_AUDIO})" if status["line"] else "not signed in"
    push = "reachable" if status["push"] else "unavailable"
    count = status["phones"]
    when = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(status["checked"]))
    return f"At {when} the line was {line}, push was {push} and {count} phone{'s' if count != 1 else ''} registered for calls."


def show():
    if sys.platform != "linux":
        print(install_help(sys.platform))
        return
    try:
        private(folder(), directory=True)
        status = json.loads(private(folder() / "status.json"))
        print(summary(status))
        if time.time() - status["checked"] > 360:
            print("This check is old. Make sure Ozen is running.")
        if status["message"] != READY:
            print(status["message"])
    except PermissionError:
        print(PRIVATE)
    except (OSError, ValueError, KeyError, TypeError, OverflowError):
        print("No call check yet. Set up calls and start Ozen on this computer.")


class HomeCalls:
    def __init__(self, hub):
        self.hub = hub
        self.check = LineCheck(None, None)
        self.problem = OFF
        self.tasks = []
        self.changed = asyncio.Event()

    def start(self):
        path = folder()
        if not any((path / name).exists() for name in ("line.json", "push.json")):
            return
        self.hub.devices_changed = self.changed.set
        if (path / "push.json").exists():
            try:
                from call_push import CallPush
                push = CallPush(path)
                push.attach(self.hub)
                self.check.push = push
            except Exception:
                log.warning("Cannot wake phones. Check push settings and run setup again.")
        if (path / "line.json").exists():
            self.tasks.append(asyncio.create_task(self.connect()))
        self.tasks.append(asyncio.create_task(self.monitor()))

    def report(self, message, kind):
        self.problem = message or None
        self.changed.set()

    async def connect(self):
        delay = 1
        while True:
            try:
                private(folder(), directory=True)
                settings = json.loads(private(folder() / "line.json"))
                line = await asyncio.wait_for(sign_in(settings, self.hub, self.report), 30)
                self.check.line = line
                self.problem = None
                self.changed.set()
                delay = 1
                try:
                    while not line.lost.is_set():
                        remaining = line.valid_until - asyncio.get_running_loop().time()
                        if remaining <= 0:
                            break
                        try:
                            await asyncio.wait_for(line.lost.wait(), remaining)
                        except asyncio.TimeoutError:
                            pass
                finally:
                    await line.close()
                raise LineError(line.status["message"], line.quiet_seconds() if line.refused else 0)
            except Exception as error:
                self.problem = explain(error)
                if isinstance(error, LineError) and error.pause:
                    delay = error.pause
            self.check.line = None
            self.changed.set()
            await asyncio.sleep(delay)
            delay = min(180, delay * 2)

    def save(self, status):
        try:
            private(folder(), directory=True)
            link_status.atomic_write(folder() / "status.json", json.dumps(status))
        except OSError:
            log.warning("Could not save call status.")
        link_status.call_notice(self.hub.folder, summary(status))

    async def monitor(self):
        while True:
            self.changed.clear()
            status = await self.check.check(self.problem)
            if self.changed.is_set():
                continue
            status.update(type="call_status", phones=len(self.hub.devices))
            self.hub.status = status
            for phone in self.hub.phones:
                phone.put_text(status)
            try:
                problem = self.problem if self.problem != OFF else ""
                await asyncio.to_thread(self.save, status)
                if not self.changed.is_set():
                    self.hub.note_line(problem or "")
            except Exception:
                log.warning("Could not update the call status on the pairing page.")
            try:
                await asyncio.wait_for(self.changed.wait(), 180)
            except asyncio.TimeoutError:
                pass

    async def close(self):
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        if self.check.push:
            self.check.push.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("setup", "status"))
    if parser.parse_args().command == "setup":
        raise SystemExit(0 if asyncio.run(setup()) else 1)
    show()
