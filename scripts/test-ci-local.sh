#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/scripts"
cp "$here/ci-local.sh" "$tmp/scripts/"
for tool in dirname rm grep head cut tail; do
    ln -s "$(command -v "$tool")" "$tmp/bin/$tool"
done
for tool in jq bash python3 swift; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$tool"
    chmod +x "$tmp/bin/$tool"
done

run() { env -i PATH="$tmp/bin" "$BASH" "$tmp/scripts/ci-local.sh"; }
fail() { echo "$1" >&2; echo "$output" >&2; exit 1; }

output=$(run)
if grep -Fiq 'all portable CI checks pass' <<< "$output"; then
    fail "The local script claimed checks it did not run."
fi
grep -Fiq 'local checks passed' <<< "$output" || fail "Missing local result."
for check in 'Android lint' 'release APK' 'device tests' 'setup tests' 'iOS'; do
    grep -Fiq "$check" <<< "$output" || fail "Missing separate check: $check"
done

printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/swift"
if output=$(run); then fail "A failed Swift check passed."; fi
grep -Fq 'FAIL  swift-test' <<< "$output" || fail "The failed check was not named."
if grep -Fiq 'local checks passed' <<< "$output"; then fail "A failed run announced success."; fi
