#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dest="${1:-/srv/nas/Agents/night-shift/ozen/alarm-set}"
mkdir -p "$dest/clips"
exec python3 -I "$here/fetch-alarm-set.py" "$here/alarm-set.tsv" "$dest"
