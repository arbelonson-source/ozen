#!/usr/bin/env bash
set -euo pipefail
APP="${1:?usage: check-bundled-models.sh path/to/Ozen.app}"
cmp "$(dirname "$0")/../notices/ios/THIRD-PARTY-NOTICES.txt" "$APP/THIRD-PARTY-NOTICES.txt"
BUNDLE="$APP/OzenKit_OzenPlatform.bundle"
for MODEL in CAMPlusPlus SileroVAD; do
  if [ ! -f "$BUNDLE/$MODEL.mlmodelc/coremldata.bin" ]; then
    echo "$MODEL is not compiled in $BUNDLE:" >&2
    ls "$BUNDLE" >&2 || true
    exit 1
  fi
done
PACKAGES=$(find "$APP" -name '*.mlpackage' -prune)
if [ -n "$PACKAGES" ]; then
  echo "The app carries uncompiled model packages:" >&2
  echo "$PACKAGES" >&2
  exit 1
fi
echo "both voice models are compiled in the app"
