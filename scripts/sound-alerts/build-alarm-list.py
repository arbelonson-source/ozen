import hashlib
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fsd50k

POSITIVE = "alarm"
FREE = ("publicdomain/zero", "/licenses/by/")
KINDS = [
    ("kitchen-timer", 30, r"kitchen.?timer|egg.?(timer|boil)|oven.?alarm|\btimer\b|microwave.?timer", None),
    ("beeper", 40, r"timer|alarm.?clock|buzzer|clock.?alarm|beep|kitchen", None),
    ("microwave", 20, None, "Microwave_oven"),
    ("vehicle-beep", 15, r"revers|backing|back.?up|forklift|lorry|truck", None),
    ("appliance", 20, r"washing|washer|dryer|dishwasher|vacuum|blender|licuadora|kettle|extractor|fridge|printer", None),
    ("phone-door", 15, None, "Telephone|Doorbell|Ringtone"),
    ("siren-horn", 10, None, "Siren|Vehicle_horn"),
    ("speech", 20, None, "Speech"),
    ("music", 20, None, "Music"),
]
BACKGROUNDS = [
    ("bg-speech", 5, None, "Speech"),
    ("bg-music", 5, None, "Music"),
    ("bg-kitchen", 4, None, "Dishes_and_pots_and_pans|Frying_\\(food\\)|Water_tap|Mechanical_fan|Crowd"),
]
SMOKE = r"smoke.?(alarm|detector)|fire.?alarm|smoke_alarm"
NOT_SMOKE = r"metal detector|hurt|^fire$|siren|bell"


def text(clip):
    return (clip["title"] + " " + " ".join(clip["tags"])).lower()


def order(name):
    return hashlib.sha1(("ozen-smoke-v1-" + name).encode()).hexdigest()


def free(clip):
    return any(mark in clip["license"] for mark in FREE)


def pick(clips, sizes, chosen, label, count, pattern, labels, minimum, maximum):
    found = []
    for name, clip in clips.items():
        if name in chosen or not free(clip) or name + ".wav" not in sizes:
            continue
        if not minimum <= sizes[name + ".wav"] <= maximum:
            continue
        if labels and not re.search(labels, clip["labels"]):
            continue
        if pattern and not re.search(pattern, text(clip)):
            continue
        found.append(name)
    found.sort(key=order)
    for name in found[:count]:
        chosen[name] = label
    return found[:count]


def main(out):
    clips = fsd50k.metadata()
    archives = {"dev": fsd50k.archive("dev"), "eval": fsd50k.archive("eval")}
    sizes = {}
    where = {}
    for split, archive in archives.items():
        for name, entry in archive.entries.items():
            sizes[name] = entry.file_size
            where[name] = split
    chosen = {}
    for name, clip in clips.items():
        if free(clip) and "Alarm" in clip["labels"] and re.search(SMOKE, text(clip)) and not re.search(NOT_SMOKE, clip["title"].lower()):
            chosen[name] = POSITIVE
    for label, count, pattern, labels in KINDS:
        wide = (60000 if label == "kitchen-timer" else 200000, 3500000)
        if label == "beeper":
            labels = "Alarm|Clock|Tick-tock|Chime|Bell"
        pick(clips, sizes, chosen, label, count, pattern, labels, *wide)
    for label, count, pattern, labels in BACKGROUNDS:
        pick(clips, sizes, chosen, label, count, pattern, labels, 1200000, 6000000)
    rows = []
    for name, label in sorted(chosen.items(), key=lambda item: (item[1], int(item[0]))):
        clip = clips[name]
        data = archives[where[name + ".wav"]].extract(name + ".wav")
        print(len(rows), name, label, flush=True)
        licence = clip["license"].split("//")[-1]
        title = re.sub(r"[\t\r\n]+", " ", clip["title"])[:80]
        who = re.sub(r"[\t\r\n]+", " ", clip["uploader"])
        rows.append("\t".join([name + ".wav", where[name + ".wav"], label, licence, who, title, fsd50k.sha256(data), str(len(data)), ""]))
    kept = []
    if os.path.exists(out):
        with open(out) as handle:
            kept = [line.rstrip("\n") for line in handle if line.split("\t")[1:2] in (["freesound"], ["soundbible"])]
    with open(out, "w") as handle:
        handle.write("file\tsplit\tlabel\tlicence\tuploader\ttitle\tsha256\tbytes\turl\n")
        handle.write("\n".join(rows + kept) + "\n")


main(sys.argv[1])
