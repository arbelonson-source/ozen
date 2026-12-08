#!/usr/bin/env bash
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
line="$(grep -F 'ozen-home-server.zip' "$root/.github/workflows/release.yml" | grep -F 'zip -q' | head -n 1)"
[[ -n "$line" ]] || { echo "FAIL: no zip line for ozen-home-server.zip in release.yml"; exit 1; }
files="${line#*ozen-home-server.zip }"
files="${files%)*}"
fails=0
unpacked="$(mktemp -d)"
trap 'rm -rf "$unpacked"' EXIT
for f in $files; do
    if [[ -f "$root/server/$f" ]]; then cp "$root/server/$f" "$unpacked/"; else echo "FAIL: release.yml lists server/$f, which does not exist"; fails=$((fails + 1)); fi
done
probe="Test-Path -LiteralPath \\(Join-Path \\\$here '[A-Za-z0-9_.-]*'\\)"
while IFS= read -r needed; do
    if [[ -f "$unpacked/$needed" ]]; then echo "ok   $needed is in the zip"; else echo "FAIL: setup-windows.ps1 uses $needed from its own folder, but release.yml does not zip it"; fails=$((fails + 1)); fi
done < <(sed -E "s/$probe//g" "$root/server/setup-windows.ps1" | grep -o "Join-Path \$here '[A-Za-z0-9_.-]*'" | sed "s/.*'\(.*\)'/\1/" | sort -u)
(( fails == 0 )) || { echo "$fails check(s) failed"; exit 1; }
echo "all checks passed"
