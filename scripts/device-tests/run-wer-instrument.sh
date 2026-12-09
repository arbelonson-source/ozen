#!/bin/bash
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT/android" || exit 2
export SELECTORS=$1
export INSTRUMENT_MINUTES=$2
bash ../scripts/device-tests/run-instrument.sh
status=$?
[ $status = 0 ] || exit $status
bash ../scripts/device-tests/check-instrument.sh app/build/instrument.txt
