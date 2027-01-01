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
stamp_at="$(grep -nF "echo \"\$TAG\" > server/VERSION" "$root/.github/workflows/release.yml" | head -n 1 | cut -d: -f1)"
zip_at="$(grep -nF 'zip -q ../ozen-home-server.zip' "$root/.github/workflows/release.yml" | head -n 1 | cut -d: -f1)"
if [[ -n "$stamp_at" && -n "$zip_at" ]] && (( stamp_at < zip_at )) && [[ " $files " == *" VERSION "* ]]; then
    echo "ok   the release stamps its tag into VERSION and zips it"
else
    echo "FAIL: release.yml must write the tag to server/VERSION before zipping, and zip it"; fails=$((fails + 1))
fi
license_at="$(grep -nF 'cp LICENSE server/LICENSE' "$root/.github/workflows/release.yml" | head -n 1 | cut -d: -f1)"
notices_at="$(grep -nF 'cp notices/server/THIRD-PARTY-NOTICES.txt server/' "$root/.github/workflows/release.yml" | head -n 1 | cut -d: -f1)"
for f in $files; do
    if [[ "$f" == VERSION && -n "$stamp_at" ]]; then echo v0.0.0 > "$unpacked/$f"
    elif [[ "$f" == LICENSE && -n "$license_at" && -n "$zip_at" ]] && (( license_at < zip_at )); then cp "$root/LICENSE" "$unpacked/"
    elif [[ "$f" == THIRD-PARTY-NOTICES.txt && -n "$notices_at" ]] && (( notices_at < zip_at )); then cp "$root/notices/server/$f" "$unpacked/"
    elif [[ -f "$root/server/$f" ]]; then cp "$root/server/$f" "$unpacked/"; else echo "FAIL: release.yml lists server/$f, which does not exist"; fails=$((fails + 1)); fi
done
if ! cmp -s "$root/notices/server/THIRD-PARTY-NOTICES.txt" "$unpacked/THIRD-PARTY-NOTICES.txt"; then
    echo "FAIL: include the third-party notices in the server zip"; fails=$((fails + 1))
fi
if ! cmp -s "$root/LICENSE" "$unpacked/LICENSE"; then
    echo "FAIL: copy the repository LICENSE into the server zip"; fails=$((fails + 1))
fi
for source in "$root"/server/*.py; do
    module="${source##*/}"
    [[ "$module" == test_*.py ]] && continue
    if [[ ! -s "$unpacked/$module" ]]; then
        echo "FAIL: the server zip is missing $module"; fails=$((fails + 1))
    fi
done
probe="Test-Path -LiteralPath \\(Join-Path \\\$here '[A-Za-z0-9_.-]*'\\)"
while IFS= read -r needed; do
    if [[ -f "$unpacked/$needed" ]]; then echo "ok   $needed is in the zip"; else echo "FAIL: setup-windows.ps1 uses $needed from its own folder, but release.yml does not zip it"; fails=$((fails + 1)); fi
done < <(sed -E "s/$probe//g" "$root/server/setup-windows.ps1" | grep -o "Join-Path \$here '[A-Za-z0-9_.-]*'" | sed "s/.*'\(.*\)'/\1/" | sort -u)
(( fails == 0 )) || { echo "$fails check(s) failed"; exit 1; }
echo "all checks passed"
