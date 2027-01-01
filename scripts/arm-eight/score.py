import json
import sys
from pathlib import Path

sys.path.insert(0, 'scripts/model-release')
import wer

refs = [json.loads(line) for line in Path(sys.argv[1]).read_text().splitlines()]
assert len(set(r['file'] for r in refs)) == len(refs) == 36
errors = words = 0
distances = []
for ref in refs:
    expected, dropped = wer.normalize_counting(ref['ref'])
    text = Path(ref['file'] + '.out').read_text()
    heard = wer.normalize(text, False, dropped > 0)
    distance = wer.edit_distance(expected, heard)
    distances.append(distance)
    errors += distance
    words += len(expected)
print("WER", sys.argv[2], errors, words, round(100 * errors / words, 3), distances)
