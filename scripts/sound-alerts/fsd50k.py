import csv
import hashlib
import http.client
import io
import struct
import json
import sys
import time
import urllib.error
import urllib.request
import zipfile
import zlib

RECORD = "https://zenodo.org/api/records/4060432/files/"
PART = 3221225472
AGENT = {"User-Agent": "sound-alert-measurement/1.0"}
TRIES = 5


def fetch(request, timeout):
    for attempt in range(1, TRIES + 1):
        try:
            with urllib.request.urlopen(request, timeout=timeout) as reply:
                return reply.read()
        except (OSError, http.client.HTTPException) as error:
            permanent = isinstance(error, urllib.error.HTTPError) and error.code < 500 and error.code != 429
            if permanent or attempt == TRIES:
                raise
            time.sleep(10 * attempt)


def get(url, start, end):
    request = urllib.request.Request(url, headers={**AGENT, "Range": "bytes=%d-%d" % (start, end)})
    return fetch(request, 120)


def download(name):
    request = urllib.request.Request(RECORD + name + "/content", headers=AGENT)
    return fetch(request, 300)


class Entry:
    def __init__(self, method, crc, packed, size, volume, offset):
        self.compress_type, self.CRC, self.compress_size, self.file_size = method, crc, packed, size
        self.volume, self.header_offset = volume, offset


class SplitArchive:
    def __init__(self, base, parts, last_size):
        self.base = base
        self.names = ["%s.z%02d" % (base, n + 1) for n in range(parts)] + [base + ".zip"]
        self.sizes = [PART] * parts + [last_size]
        self.entries = {}
        self.index(last_size)

    def index(self, size):
        url = RECORD + self.names[-1] + "/content"
        tail = get(url, size - 70000, size - 1)
        at = tail.rindex(b"PK\x05\x06")
        count, directory, where = struct.unpack("<HII", tail[at + 10:at + 20])
        if where == 0xFFFFFFFF or count == 0xFFFF:
            at64 = tail.rindex(b"PK\x06\x06")
            count, directory, where = struct.unpack("<QQQ", tail[at64 + 32:at64 + 56])
        data = get(url, where, where + directory - 1)
        position = 0
        for _ in range(count):
            fields = struct.unpack("<HHHHHHIIIHHHHHII", data[position + 4:position + 46])
            method, crc, packed, size, name_size, extra_size, note_size, volume, offset = (
                fields[3], fields[6], fields[7], fields[8], fields[9], fields[10], fields[11], fields[12], fields[15])
            name = data[position + 46:position + 46 + name_size].decode()
            if offset == 0xFFFFFFFF or packed == 0xFFFFFFFF:
                raise ValueError("zip64 entry " + name)
            if not name.endswith("/"):
                self.entries[name.rsplit("/", 1)[-1]] = Entry(method, crc, packed, size, volume, offset)
            position += 46 + name_size + extra_size + note_size

    def read(self, part, offset, count):
        out = b""
        while offset >= self.sizes[part]:
            offset -= self.sizes[part]
            part += 1
        while count > 0:
            room = min(count, self.sizes[part] - offset)
            out += get(RECORD + self.names[part] + "/content", offset, offset + room - 1)
            count -= room
            part, offset = part + 1, 0
        return out

    def extract(self, name):
        info = self.entries[name]
        head = self.read(info.volume, info.header_offset, 30)
        skip = 30 + int.from_bytes(head[26:28], "little") + int.from_bytes(head[28:30], "little")
        raw = self.read(info.volume, info.header_offset + skip, info.compress_size)
        data = zlib.decompress(raw, -15) if info.compress_type == 8 else raw
        if zlib.crc32(data) != info.CRC:
            raise ValueError("bad crc " + name)
        return data


def archive(split):
    if split == "dev":
        return SplitArchive("FSD50K.dev_audio", 5, 2306663327)
    return SplitArchive("FSD50K.eval_audio", 1, 3037675767)


def metadata():
    ground = zipfile.ZipFile(io.BytesIO(download("FSD50K.ground_truth.zip")))
    meta = zipfile.ZipFile(io.BytesIO(download("FSD50K.metadata.zip")))
    clips = {}
    for split in ("dev", "eval"):
        labels = {}
        text = ground.read("FSD50K.ground_truth/%s.csv" % split).decode()
        for row in csv.DictReader(io.StringIO(text)):
            labels[row["fname"]] = row["labels"]
        info = json.loads(meta.read("FSD50K.metadata/%s_clips_info_FSD50K.json" % split))
        for key, value in info.items():
            clips[key] = dict(value, split=split, labels=labels.get(key, ""))
    return clips


def sha256(data):
    return hashlib.sha256(data).hexdigest()
