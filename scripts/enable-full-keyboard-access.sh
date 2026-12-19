#!/bin/bash
set -eu
UDID=${1:?usage: $0 <simulator id>}
SIMCTL=${ENABLE_FKA_SIMCTL:-xcrun simctl}
$SIMCTL spawn "$UDID" defaults write com.apple.Accessibility FullKeyboardAccessEnabled -bool true
$SIMCTL spawn "$UDID" defaults write com.apple.Accessibility KeyboardFullKeyboardAccessEnabled -bool true
$SIMCTL shutdown "$UDID"
$SIMCTL boot "$UDID"
$SIMCTL bootstatus "$UDID"
VALUE=$($SIMCTL spawn "$UDID" defaults read com.apple.Accessibility FullKeyboardAccessEnabled | tr -d '[:space:]')
if [ "$VALUE" != 1 ]; then
  echo "Full Keyboard Access did not stay on after the restart (FullKeyboardAccessEnabled reads '$VALUE') on $UDID" >&2
  exit 1
fi
echo "Full Keyboard Access is on for $UDID"
