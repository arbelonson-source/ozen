#!/usr/bin/env bash
set -euo pipefail
if [ $# -ne 4 ]; then
    echo "usage: $0 <Ozen-Home-Setup.cmd> <release tag> <ozen-home-server.zip> <output .cmd>" >&2
    exit 2
fi
cmd=$1; tag=$2; zip=$3; out=$4
if ! printf '%s' "$tag" | grep -Eq '^[A-Za-z0-9._-]+$'; then
    echo "stamp-home-setup: odd release tag: $tag" >&2
    exit 1
fi
hash=$(sha256sum "$zip" | cut -d' ' -f1)
for key in OZEN_RELEASE_TAG OZEN_ZIP_SHA256; do
    if [ "$(grep -c "^set \"$key=\"" "$cmd")" -ne 1 ]; then
        echo "stamp-home-setup: $cmd needs exactly one empty set \"$key=\" line" >&2
        exit 1
    fi
done
sed -e "s/^set \"OZEN_RELEASE_TAG=\"/set \"OZEN_RELEASE_TAG=$tag\"/" \
    -e "s/^set \"OZEN_ZIP_SHA256=\"/set \"OZEN_ZIP_SHA256=$hash\"/" "$cmd" > "$out"
grep -q "^set \"OZEN_RELEASE_TAG=$tag\"" "$out"
grep -q "^set \"OZEN_ZIP_SHA256=$hash\"" "$out"
