import os
import sys

import numpy
from ai_edge_litert.interpreter import Interpreter

WINDOW = 15600
HOP = 7800
WANTED = ["Smoke detector, smoke alarm", "Fire alarm", "Alarm", "Alarm clock", "Beep, bleep"]


def main(model, labels, mixed, out):
    with open(labels) as handle:
        names = handle.read().splitlines()
    columns = [names.index(name) for name in WANTED]
    interpreter = Interpreter(model_path=model, num_threads=1)
    interpreter.allocate_tensors()
    source = interpreter.get_input_details()[0]["index"]
    target = interpreter.get_output_details()[0]["index"]
    with open(out, "w") as handle:
        handle.write("name\tstart\tsmoke\tfire_alarm\talarm\talarm_clock\tbeep\n")
        for file in sorted(os.listdir(mixed)):
            if not file.endswith(".pcm"):
                continue
            sound = numpy.fromfile(os.path.join(mixed, file), dtype="<i2").astype(numpy.float32) / 32768
            for start in range(0, len(sound) - WINDOW + 1, HOP):
                interpreter.set_tensor(source, sound[start:start + WINDOW])
                interpreter.invoke()
                scores = interpreter.get_tensor(target).reshape(-1)
                values = "\t".join("%.4f" % scores[column] for column in columns)
                handle.write("%s\t%.4f\t%s\n" % (file[:-4], start / 16000, values))


main(*sys.argv[1:5])
