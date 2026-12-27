import os
import subprocess
import sys

import numpy

RATE = 16000
LONGEST = 3


def main(source, dest):
    os.makedirs(dest, exist_ok=True)
    for kind in ("alarms", "household"):
        folder = os.path.join(source, kind)
        for file in sorted(os.listdir(folder)):
            command = ["ffmpeg", "-v", "error", "-i", os.path.join(folder, file), "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"]
            sound = numpy.frombuffer(subprocess.run(command, check=True, capture_output=True).stdout, dtype="<i2")
            if len(sound) < LONGEST * RATE:
                sound = numpy.tile(sound, LONGEST * RATE // max(len(sound), 1) + 1)[:LONGEST * RATE]
            sound.tofile(os.path.join(dest, kind + "__" + os.path.splitext(file)[0] + ".pcm"))


main(*sys.argv[1:3])
