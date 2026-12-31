#!/usr/bin/env bash
set -u
log=${1:?usage: verify-tests-ran.sh <xcodebuild-raw.log> [--swift-testing]}
[ -f "$log" ] || { echo "No log at $log" >&2; exit 1; }
start=$(grep -n '^===== xcodebuild test attempt' "$log" | tail -n 1 | cut -d: -f1 || true)
last=$(tail -n +"${start:-1}" "$log")
count='Executed [1-9][0-9]* tests?,'
if [ "${2:-}" = --swift-testing ]; then
  count+='|Test run with [1-9][0-9]* tests? '
fi
if ! grep -qE "$count" <<< "$last"; then
  echo "No tests were actually executed - failing rather than trusting a green checkmark." >&2
  grep -E "Executed|Test Suite|Test run" <<< "$last" || true
  exit 1
fi
grep -E "$count" <<< "$last" | tail -n 1
