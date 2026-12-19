import csv
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def main(sirens, backgrounds, alarm_manifest, siren_manifest, out):
    with open(alarm_manifest) as handle:
        rows = [r for r in csv.DictReader(handle, delimiter="\t") if r["label"].startswith("bg-")]
    with open(siren_manifest) as handle:
        new = list(csv.DictReader(handle, delimiter="\t"))
    folder = os.path.join(out, "clips")
    os.makedirs(folder, exist_ok=True)
    lines = ["file\tlabel\ttitle"]
    for row in rows:
        link = os.path.join(folder, row["file"])
        if not os.path.lexists(link):
            os.symlink(os.path.realpath(os.path.join(backgrounds, row["file"])), link)
        lines.append("%s\t%s\t%s" % (row["file"], row["label"], row["title"]))
    for row in new:
        name = row["stem"] + ".wav"
        link = os.path.join(folder, name)
        if not os.path.lexists(link):
            os.symlink(os.path.realpath(os.path.join(sirens, name)), link)
        lines.append("%s\talarm\t%s" % (name, row["title"]))
    manifest = os.path.join(out, "mix-manifest.tsv")
    with open(manifest, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    subprocess.run([sys.executable, "-I", os.path.join(HERE, "mix-alarm-set.py"), folder, manifest, os.path.join(out, "mixed")], check=True)


if __name__ == "__main__":
    main(*sys.argv[1:6])
