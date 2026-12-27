#!/usr/bin/env bash
set -euo pipefail
cli=$1 model=$2 clips=$3 reports=$4
mkdir -p "$reports"
files=$(python3 -I -c 'import json,sys
for l in open(sys.argv[1], encoding="utf-8"):
    if l.strip(): print(json.loads(l)["file"])' "$clips/refs.jsonl")
while IFS= read -r file; do
  [ -n "$file" ] || continue
  "$cli" -m "$model" -l he -nt -np -f "$clips/$file" 2>/dev/null | tr '\n' ' ' > "$reports/${file%.wav}.txt"
done <<< "$files"
