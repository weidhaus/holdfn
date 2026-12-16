#!/bin/bash
# TEMP (branch only): iPhone screenshots for the review.
set -u
OUT="$RUNNER_TEMP/shots"; mkdir -p "$OUT"
xcrun simctl list runtimes
DEV=$(xcrun simctl list devices available | grep -E '^\s+iPhone 1[67]( Pro)? \(' | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
if [ -z "$DEV" ]; then
  RT=$(xcrun simctl list runtimes | grep -E '^iOS' | tail -1 | awk '{print $NF}')
  DEV=$(xcrun simctl create shots "iPhone 17" "$RT")
fi
echo "device $DEV"
xcrun simctl boot "$DEV" 2>/dev/null; xcrun simctl bootstatus "$DEV" -b
set -o pipefail
xcodebuild -project iOS/HoldFn.xcodeproj -scheme HoldFn -destination "id=$DEV" -derivedDataPath /tmp/hf-ios-sim build 2>&1 | grep -E 'error:|\*\* BUILD' | tail -40
set +o pipefail
xcrun simctl install "$DEV" /tmp/hf-ios-sim/Build/Products/Debug-iphonesimulator/HoldFn.app
xcrun simctl status_bar "$DEV" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 2>/dev/null
shot() { # name, args...
  local name=$1; shift
  for a in light dark; do
    xcrun simctl terminate "$DEV" com.holdfn.HoldFn 2>/dev/null
    xcrun simctl ui "$DEV" appearance $a
    xcrun simctl launch "$DEV" com.holdfn.HoldFn -AppleLocale en_DE -appearance $a "$@"
    sleep 4; xcrun simctl io "$DEV" screenshot "$OUT/$name-$a.png"
  done
}
shot library -HoldFnFixture library
shot ready -HoldFnFixture ready -HoldFnScreen recording
shot settings -HoldFnFixture library -HoldFnScreen settings
shot mac -HoldFnFixture macPaired -HoldFnScreen mac
shot pair -HoldFnFixture empty -HoldFnScreen pair
shot mac-transcribing -HoldFnFixture macTranscribing -HoldFnScreen recording
shot onboarding -HoldFnFixture onboarding
shot capture -HoldFnFixture recording
xcrun simctl terminate "$DEV" com.holdfn.HoldFn
ls "$OUT"
