#!/bin/zsh
# Watch app tests: the Watch app against the real iPhone app, on a pair of
# simulators (docs/TESTING.md).
#
# Usage: tools/watchtest.sh [iphone-udid] [watch-udid]
#   Default: its own pair, created on first use. The iPhone runs iOS 26.0
#   because the iOS 27.0 and 27.3 simulators refuse alarm permission without
#   asking, and then no alarm can be set.
#   DERIVED_DATA and RESULT_BUNDLE work as in tools/test.sh;
#   UNIT_RESULT_BUNDLE keeps the result of the unit tests, and COVERAGE=YES
#   measures coverage (tools/coverage.sh).
#   Not after 11:15 PM: the fictional meetings must still be today.
set -euo pipefail
cd "$(dirname "$0")/.."

device() { xcrun simctl list devices available | grep -F "    $1 (" | grep -oE '[0-9A-F-]{36}' | head -1 || true; }
PHONE="${1:-$(device "MeetingAlarm Watch Test iPhone")}"
WATCH="${2:-$(device "MeetingAlarm Watch Test")}"
if [ -z "$PHONE" ] || [ -z "$WATCH" ]; then
  SIM=com.apple.CoreSimulator
  PHONE=$(xcrun simctl create "MeetingAlarm Watch Test iPhone" $SIM.SimDeviceType.iPhone-17-Pro $SIM.SimRuntime.iOS-26-0)
  WATCH=$(xcrun simctl create "MeetingAlarm Watch Test" $SIM.SimDeviceType.Apple-Watch-Series-11-42mm $SIM.SimRuntime.watchOS-27-0)
  xcrun simctl pair "$WATCH" "$PHONE" > /dev/null
fi
DATA="${DERIVED_DATA:-build/watch}"
APP="$DATA/Build/Products/Debug-iphonesimulator/MeetingAlarm.app"
OPTIONS=()
if [ -n "${RESULT_BUNDLE:-}" ]; then OPTIONS+=(-resultBundlePath "$RESULT_BUNDLE"); fi
UNIT_OPTIONS=()
if [ -n "${UNIT_RESULT_BUNDLE:-}" ]; then UNIT_OPTIONS+=(-resultBundlePath "$UNIT_RESULT_BUNDLE"); fi

# Right after a start the iOS 26.0 simulator shows a ringing alarm only as two
# small bells in the Dynamic Island, without Snooze; later ones come large. So
# only then the snooze test may try again.
AGAIN=()
if ! xcrun simctl list devices booted | grep -qF "$PHONE"; then AGAIN=(-retry-tests-on-failure -test-iterations 3); fi
for DEVICE in "$PHONE" "$WATCH"; do
  xcrun simctl boot "$DEVICE" 2>/dev/null || true
  xcrun simctl bootstatus "$DEVICE" -b > /dev/null
done
# A refused alarm permission sticks until the app is removed.
xcrun simctl uninstall "$PHONE" com.0xh4ck32.schedulesiren || true
xcrun simctl privacy "$PHONE" grant calendar com.0xh4ck32.schedulesiren

# Also answers the iPhone's alarm permission prompt.
echo "==> iPhone app: snooze a ringing alarm"
TEST_RUNNER_RING_ALARM=1 xcodebuild test -project MeetingAlarm.xcodeproj -scheme MeetingAlarm \
  -destination "platform=iOS Simulator,id=$PHONE" -derivedDataPath "$DATA" \
  -only-testing:MeetingAlarmUITests/SnoozeUITests \
  -parallel-testing-enabled NO "${AGAIN[@]}" -quiet

echo "==> Watch app build"
xcodebuild build-for-testing -project MeetingAlarm.xcodeproj -scheme MeetingAlarmWatch \
  -destination "platform=watchOS Simulator,id=$WATCH" -derivedDataPath "$DATA" -enableCodeCoverage "${COVERAGE:-NO}" -quiet

WATCH_TESTS=(xcodebuild test-without-building -project MeetingAlarm.xcodeproj -scheme MeetingAlarmWatch
  -destination "platform=watchOS Simulator,id=$WATCH" -derivedDataPath "$DATA" -enableCodeCoverage "${COVERAGE:-NO}" -quiet)
SNOOZED=MeetingAlarmWatchUITests/MeetingAlarmWatchUITests/test0ASnoozedMeetingStaysAfterItsStart

echo "==> Watch app unit tests"
"${WATCH_TESTS[@]}" -only-testing:MeetingAlarmWatchTests "${UNIT_OPTIONS[@]}"

echo "==> Watch app: snoozed meeting"
TEST_RUNNER_SNOOZED=1 "${WATCH_TESTS[@]}" -only-testing:$SNOOZED

echo "==> Watch app tests"
xcrun simctl install "$PHONE" "$APP"
# The Watch app once redrew without end: every tap still worked, only late.
rests() {
  local pid=$2 before after
  seconds() { ps -o time= -p "$pid" | awk -F: '{ print $1 * 60 + $2 }'; }
  sleep 8 # opening the app is allowed to take work
  before=$(seconds); sleep 5; after=$(seconds)
  printf "%s at rest: %.0f%% CPU\n" "$1" $(( (after - before) * 20 ))
  if (( after - before > 1 )); then echo "$1 never rests" >&2; return 1; fi
}
echo "==> Both apps rest while nobody touches them"
# One meeting, so the Watch's whole list is on screen: only then did it happen.
PHONE_PID=$(xcrun simctl launch --terminate-running-process "$PHONE" com.0xh4ck32.schedulesiren -MAUITestReset -MASeedDemoData -MASeedCloseTogether -MASeedOneToday | awk '{ print $2 }')
xcrun simctl install "$WATCH" "$DATA/Build/Products/Debug-watchsimulator/MeetingAlarmWatch.app"
WATCH_PID=$(xcrun simctl launch --terminate-running-process "$WATCH" com.0xh4ck32.schedulesiren.watchkitapp | awk '{ print $2 }')
rests "iPhone app" "$PHONE_PID"
rests "Watch app" "$WATCH_PID"

# With made-up other devices, which the Watch lists during a pause.
xcrun simctl launch --terminate-running-process "$PHONE" com.0xh4ck32.schedulesiren -MAUITestReset -MASeedDemoData -MASeedCloseTogether -MASeedFreeEvent -MAPauseDevices > /dev/null

"${WATCH_TESTS[@]}" -only-testing:MeetingAlarmWatchUITests -skip-testing:$SNOOZED "${OPTIONS[@]}"
echo "==> Watch tests passed"
