#!/usr/bin/env bash
set -u
log=${1:?usage: verify-tests-ran.sh <xcodebuild-raw.log>}
[ -f "$log" ] || { echo "No log at $log" >&2; exit 1; }
start=$(grep -n '^===== xcodebuild test attempt' "$log" | tail -n 1 | cut -d: -f1 || true)
last=$(tail -n +"${start:-1}" "$log")
if ! grep -qE "Executed [1-9][0-9]* tests?," <<< "$last"; then
  echo "No tests were actually executed - failing rather than trusting a green checkmark." >&2
  grep -E "Executed|Test Suite" "$log" || true
  exit 1
fi
grep -E "Executed [0-9]+ tests?," <<< "$last" | tail -n 1
