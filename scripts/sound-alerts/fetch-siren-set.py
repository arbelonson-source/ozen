import csv
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fsd50k


def convert(source, target):
    command = ["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", source, "-ac", "1", "-ar", "16000", target]
    subprocess.run(command, check=True)


def download(url):
    request = urllib.request.Request(url, headers=fsd50k.AGENT)
    for attempt in range(1, 8):
        try:
            return fsd50k.fetch(request, 120)
        except urllib.error.HTTPError as error:
            if error.code != 429 or attempt == 7:
                raise
            time.sleep(60 * attempt)


def main(manifest, dest):
    with open(manifest) as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    raw = os.path.join(dest, "raw")
    clips = os.path.join(dest, "clips")
    os.makedirs(raw, exist_ok=True)
    os.makedirs(clips, exist_ok=True)
    for row in rows:
        path = os.path.join(raw, row["file"])
        data = open(path, "rb").read() if os.path.exists(path) else None
        if data is None or fsd50k.sha256(data) != row["sha256"]:
            time.sleep(10)
            data = download(row["url"])
            if fsd50k.sha256(data) != row["sha256"]:
                sys.exit("checksum mismatch: " + row["file"])
            with open(path, "wb") as out:
                out.write(data)
        convert(path, os.path.join(clips, row["stem"] + ".wav"))
    print("%d recordings in %s" % (len(rows), dest))


if __name__ == "__main__":
    main(*sys.argv[1:3])
