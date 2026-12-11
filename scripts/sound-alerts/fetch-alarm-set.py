import os
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fsd50k


def main(listing, dest):
    with open(listing) as handle:
        header = handle.readline().rstrip("\n").split("\t")
        rows = [dict(zip(header, line.rstrip("\n").split("\t"))) for line in handle if line.strip()]
    archives = {}
    kept = 0
    for row in rows:
        path = os.path.join(dest, "clips", row["file"])
        if os.path.exists(path) and fsd50k.sha256(open(path, "rb").read()) == row["sha256"]:
            kept += 1
            continue
        split = row["split"]
        if row["url"]:
            request = urllib.request.Request(row["url"], headers=fsd50k.AGENT)
            data = urllib.request.urlopen(request, timeout=120).read()
        else:
            if split not in archives:
                archives[split] = fsd50k.archive(split)
            data = archives[split].extract(row["file"])
        if fsd50k.sha256(data) != row["sha256"]:
            sys.exit("checksum mismatch: " + row["file"])
        with open(path, "wb") as out:
            out.write(data)
    with open(os.path.join(dest, "manifest.tsv"), "w") as out:
        out.write("file\tlabel\tlicence\tattribution\n")
        for row in rows:
            stem = row["file"][:-4]
            if row["split"] == "soundbible":
                page = "https://soundbible.com/%s-%s.html" % (stem.split("-")[1], row["title"].replace(" ", "-"))
                via = "SoundBible"
            else:
                page = "https://freesound.org/s/%s/" % stem
                via = "Freesound preview" if row["split"] == "freesound" else "via FSD50K, Zenodo 4060432"
            credit = "%s, \"%s\", %s (%s)" % (row["uploader"], row["title"], page, via)
            out.write("\t".join([row["file"], row["label"], row["licence"], credit]) + "\n")
    print("%d clips in %s (%d already present)" % (len(rows), dest, kept))


main(sys.argv[1], sys.argv[2])
