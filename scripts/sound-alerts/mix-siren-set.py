import csv
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def link(source, target):
    if os.path.islink(target):
        if os.readlink(target) == source:
            return
        os.remove(target)
    elif os.path.lexists(target):
        sys.exit(target + " is not a link: use an empty output folder")
    os.symlink(source, target)


def main(sirens, backgrounds, alarm_manifest, siren_manifest, out):
    with open(alarm_manifest) as handle:
        rows = [r for r in csv.DictReader(handle, delimiter="\t") if r["label"].startswith("bg-")]
    with open(siren_manifest) as handle:
        new = list(csv.DictReader(handle, delimiter="\t"))
    folder = os.path.join(out, "clips")
    os.makedirs(folder, exist_ok=True)
    lines = ["file\tlabel\ttitle"]
    for row in rows:
        path = os.path.join(folder, row["file"])
        link(os.path.realpath(os.path.join(backgrounds, row["file"])), path)
        lines.append("%s\t%s\t%s" % (row["file"], row["label"], row["title"]))
    for row in new:
        name = row["stem"] + ".wav"
        path = os.path.join(folder, name)
        link(os.path.realpath(os.path.join(sirens, name)), path)
        lines.append("%s\talarm\t%s" % (name, row["title"]))
    manifest = os.path.join(out, "mix-manifest.tsv")
    with open(manifest, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    subprocess.run([sys.executable, "-I", os.path.join(HERE, "mix-alarm-set.py"), folder, manifest, os.path.join(out, "mixed")], check=True)


if __name__ == "__main__":
    main(*sys.argv[1:6])
