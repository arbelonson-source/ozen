#!/bin/bash
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT/android" || exit 2
export SELECTORS=$1
export INSTRUMENT_MINUTES=$2
exec bash ../scripts/device-tests/run-instrument.sh
