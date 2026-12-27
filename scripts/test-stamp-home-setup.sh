#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(dirname "$here")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
printf 'fake zip contents\n' > "$tmp/z.zip"
want=$(sha256sum "$tmp/z.zip" | cut -d' ' -f1)
"$here/stamp-home-setup.sh" "$repo/server/Ozen-Home-Setup.cmd" v1.2.3 "$tmp/z.zip" "$tmp/out.cmd"
grep -q "^set \"OZEN_RELEASE_TAG=v1.2.3\"" "$tmp/out.cmd" || fail "tag not stamped"
grep -q "^set \"OZEN_ZIP_SHA256=$want\"" "$tmp/out.cmd" || fail "hash not stamped"
if grep -q 'OZEN_RELEASE_TAG=""' "$tmp/out.cmd"; then fail "empty tag left"; fi
[ "$(grep -c $'\r$' "$tmp/out.cmd")" -eq "$(wc -l < "$tmp/out.cmd")" ] || fail "CRLF line endings were lost"
diff <(grep -v '^set "OZEN_\(RELEASE_TAG\|ZIP_SHA256\)=' "$repo/server/Ozen-Home-Setup.cmd") <(grep -v '^set "OZEN_\(RELEASE_TAG\|ZIP_SHA256\)=' "$tmp/out.cmd") || fail "other lines changed"
grep -q '^set "OZEN_RELEASE_TAG="' "$repo/server/Ozen-Home-Setup.cmd" || fail "repo file must stay unstamped"
printf 'set "OZEN_RELEASE_TAG="\n' > "$tmp/bad.cmd"
if "$here/stamp-home-setup.sh" "$tmp/bad.cmd" v1 "$tmp/z.zip" "$tmp/o2.cmd" 2>/dev/null; then fail "missing hash line must be refused"; fi
if "$here/stamp-home-setup.sh" "$repo/server/Ozen-Home-Setup.cmd" 'v1"; calc' "$tmp/z.zip" "$tmp/o3.cmd" 2>/dev/null; then fail "odd tag must be refused"; fi
echo "stamp-home-setup: all checks pass"
