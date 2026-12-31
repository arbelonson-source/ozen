import shlex
import sys
from pathlib import Path


def launcher_options(path):
    windows = path.suffix == ".cmd"
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        if "ozen_server.py" not in line or line.lstrip().startswith("#"):
            continue
        lexer = shlex.shlex(line, posix=True)
        lexer.whitespace_split = True
        if windows:
            lexer.escape = ""
            lexer.commenters = ""
            lexer.quotes = '"'
        words = list(lexer)
        args = words[3:] if words[:1] == ["exec"] else words[2:]
        if windows:
            pairs = list(zip(args, args[1:]))
            if ("--final-model", "ivrit-ai/whisper-large-v3-ct2") in pairs:
                i = pairs.index(("--final-model", "ivrit-ai/whisper-large-v3-ct2"))
                del args[i:i + 2]
            if ">>" in args:
                i = args.index(">>")
                del args[i:i + 3]
            if "--log-file" in args:
                i = args.index("--log-file")
                if args[i + 1].lower().endswith("\\server.log"):
                    del args[i:i + 2]
        else:
            args = args[:args.index("||")] if "||" in args else args
            args = [arg for arg in args if arg != "$@"]
            if args[:4] == ["--device", "cpu", "--compute-type", "int8"]:
                args = args[4:]
        return [arg for arg in args if arg != "@options.txt"]
    return []


def service_options(unit, launcher):
    for line in unit.read_text(encoding="utf-8").splitlines():
        key, _, value = line.partition("=")
        if key.strip() == "ExecStart":
            words = shlex.split(value)
            if words and words[0].replace("%%", "%").replace("%h", str(Path.home())) == str(launcher):
                return [word.replace("%%", "%") for word in words[1:]]
    return []


def migrate(launcher, unit=None):
    options = launcher.with_name("options.txt")
    if options.exists():
        return
    args = launcher_options(launcher) if launcher.is_file() else []
    if unit and unit.is_file():
        args.extend(service_options(unit, launcher))
    with options.open("x", encoding="utf-8") as out:
        if args:
            print(shlex.join(args), file=out)


if __name__ == "__main__":
    migrate(*map(Path, sys.argv[1:]))
