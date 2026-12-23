#!/bin/zsh
# End-to-end tests of the Mac app with fictional meetings (docs/TESTING.md).
# Needs a person at the Mac: macOS asks for the password, then the tests use
# the pointer and the keyboard until they end.
#
# Usage: tools/mactest.sh [-only-testing:MeetingAlarmMacUITests/…]
set -uo pipefail
cd "$(dirname "$0")/.."
DATA="${DERIVED_DATA:-$PWD/build/mactest}"
RESULT="${RESULT_BUNDLE:-$DATA/mactest.xcresult}"
INSTALLED="/Applications/Schedule Siren.app"
OPTIONS=(-project MeetingAlarm.xcodeproj -scheme MeetingAlarmMacUI -destination platform=macOS
  -derivedDataPath "$DATA" -enableCodeCoverage "${COVERAGE:-NO}" -quiet)
# The sandbox keeps the app from writing its coverage data.
[ "${COVERAGE:-NO}" = YES ] && OPTIONS+=(ENABLE_APP_SANDBOX=NO CODE_SIGN_ENTITLEMENTS=)
xcodebuild build-for-testing "${OPTIONS[@]}" || exit 1

# The same app as the one under test: two would share the Join shortcut.
PID=$(pgrep -f "^$INSTALLED/Contents/MacOS/" || true)
if [ -n "$PID" ]; then
  trap 'open "$INSTALLED"' EXIT
  kill $=PID
fi
rm -rf "$RESULT"
xcodebuild test-without-building "${OPTIONS[@]}" -resultBundlePath "$RESULT" "$@"
