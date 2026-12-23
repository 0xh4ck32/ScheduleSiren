#!/bin/zsh
# Tests for Schedule Siren (docs/TESTING.md).
#
# Usage: tools/test.sh [quick|full] [simulator-udid]
#   quick (default)  core + app + Mac unit tests + SmokeUITests. Use while building.
#   full             every test, UI classes in parallel on simulator clones.
#                    Run before each merge.
#   Default simulator: iPhone 17 Pro (iOS 26.0). Sessions working at the same
#   time should each pass their own.
#   DERIVED_DATA=/some/folder keeps the build apart from other builds.
set -uo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-quick}"
SIM_UDID="${2:-6843A3AF-DE95-470D-A6A6-86F841C552C3}"
case "$MODE" in
  quick) OPTIONS=(-only-testing:MeetingAlarmTests -only-testing:MeetingAlarmUITests/SmokeUITests
                 -parallel-testing-enabled NO) ;;
  full)  OPTIONS=(-parallel-testing-enabled YES -parallel-testing-worker-count 3) ;;
  *) echo "Usage: tools/test.sh [quick|full] [simulator-udid]" >&2; exit 2 ;;
esac

MAC_OPTIONS=()
[ -n "${DERIVED_DATA:-}" ] && OPTIONS+=(-derivedDataPath "$DERIVED_DATA") && MAC_OPTIONS+=(-derivedDataPath "$DERIVED_DATA")
[ -n "${RESULT_BUNDLE:-}" ] && OPTIONS+=(-resultBundlePath "$RESULT_BUNDLE")

# The core tests need no simulator: run them beside the app build.
CORE_LOG="$(mktemp)"
(cd MeetingAlarmCore && swift test) > "$CORE_LOG" 2>&1 &
CORE_PID=$!

# Granted up front so no calendar prompt interrupts the tests.
xcrun simctl boot "$SIM_UDID" 2>/dev/null
xcrun simctl bootstatus "$SIM_UDID" -b > /dev/null
xcrun simctl privacy "$SIM_UDID" grant calendar com.0xh4ck32.schedulesiren

echo "==> App tests ($MODE)"
xcodebuild test \
  -project MeetingAlarm.xcodeproj \
  -scheme MeetingAlarm \
  -destination "platform=iOS Simulator,id=$SIM_UDID" \
  "${OPTIONS[@]}" \
  -quiet
APP=$?

# These never start the Mac app or cover the screen.
echo "==> Mac app tests"
xcodebuild test \
  -project MeetingAlarm.xcodeproj \
  -scheme MeetingAlarmMac \
  -destination "platform=macOS" \
  "${MAC_OPTIONS[@]}" \
  -quiet
MAC=$?

echo "==> Core tests"
wait $CORE_PID
CORE=$?
if [ $CORE = 0 ]; then tail -1 "$CORE_LOG"; else cat "$CORE_LOG"; fi
rm -f "$CORE_LOG"

if [ $APP != 0 ] || [ $MAC != 0 ] || [ $CORE != 0 ]; then
  echo "==> FAILED (app tests: exit $APP, Mac app tests: exit $MAC, core tests: exit $CORE)"
  exit 1
fi
echo "==> All $MODE tests passed"
