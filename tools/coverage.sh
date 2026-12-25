#!/bin/zsh
# Line coverage of each part of the app, with unit and end-to-end tests
# measured apart (docs/TESTING.md). Fails when a part is below 80%.
#
# Usage: tools/coverage.sh [core] [iphone] [watch] [mac]     (default: these four)
#        tools/coverage.sh mac-e2e      (takes over the screen, see mactest.sh)
#   DERIVED_DATA=/some/folder keeps the builds and results apart from others.
set -uo pipefail
cd "$(dirname "$0")/.."
PARTS=("$@"); [ $# = 0 ] && PARTS=(core iphone watch mac)
DATA="${DERIVED_DATA:-$PWD/build/coverage}"
OUT="$DATA/results"
SIM_UDID=6843A3AF-DE95-470D-A6A6-86F841C552C3
IPAD_UDID=F3C6866F-FF37-48EB-922B-B14C393AA16B
mkdir -p "$OUT"
FAILED=0

# result <name> <result bundle> <built product> [folder]
# With a folder, only its files count: widgets are compiled into the tests.
result() {
  xcrun xccov view --report --json "$2" | python3 -c '
import json, sys
name, product, folder = sys.argv[1:4]
files = [f for t in json.load(sys.stdin)["targets"] if t["name"] == product for f in t["files"] if folder in f["path"]]
lines = sum(f["executableLines"] for f in files)
percent = 100 * sum(f["coveredLines"] for f in files) / lines if lines else 0
print(f"{name:28} {percent:5.1f}%" + ("" if percent >= 80 else "   below 80%"))
sys.exit(percent < 80)' "$1" "$3" "${4:-}" || FAILED=1
}

# run <name> <command...>: keeps the log, and reports a failed run.
run() {
  echo "==> $1" >&2
  "${@:2}" > "$OUT/$1.log" 2>&1 || { echo "$1: tests FAILED, see $OUT/$1.log"; FAILED=1; }
}

tests() { xcodebuild test -project MeetingAlarm.xcodeproj -derivedDataPath "$DATA" -enableCodeCoverage YES -quiet "$@"; }

for PART in "${PARTS[@]}"; do
  rm -rf "$OUT/$PART"*.xcresult(N)
  case "$PART" in
    core)
      run core swift test --package-path MeetingAlarmCore --enable-code-coverage
      python3 -c '
import json, sys
files = [f for f in json.load(open(sys.argv[1]))["data"][0]["files"] if "/Sources/MeetingAlarmCore/" in f["filename"]]
for f in files:
    print("    {:40} {:5.1f}%".format(f["filename"].rsplit("/", 1)[-1], f["summary"]["lines"]["percent"]))
percent = 100 * sum(f["summary"]["lines"]["covered"] for f in files) / sum(f["summary"]["lines"]["count"] for f in files)
name = "Core, unit"
print(f"{name:28} {percent:5.1f}%" + ("" if percent >= 80 else "   below 80%"))
sys.exit(percent < 80)' "$(swift test --package-path MeetingAlarmCore --show-codecov-path)" || FAILED=1 ;;
    iphone)
      xcrun simctl boot $SIM_UDID 2>/dev/null
      xcrun simctl bootstatus $SIM_UDID -b > /dev/null
      xcrun simctl privacy $SIM_UDID grant calendar com.0xh4ck32.schedulesiren
      IPHONE=(-scheme MeetingAlarm -destination "platform=iOS Simulator,id=$SIM_UDID")
      run iphone-unit tests "${IPHONE[@]}" -only-testing:MeetingAlarmTests -resultBundlePath "$OUT/iphone-unit.xcresult"
      run iphone-e2e tests "${IPHONE[@]}" -only-testing:MeetingAlarmUITests -parallel-testing-enabled YES \
        -parallel-testing-worker-count 3 -resultBundlePath "$OUT/iphone-e2e.xcresult"
      # A real alarm needs the simulator to itself. The parallel run skips these.
      run iphone-ringing env TEST_RUNNER_RING_ALARM=1 xcodebuild test -project MeetingAlarm.xcodeproj -derivedDataPath "$DATA" \
        -enableCodeCoverage YES -quiet "${IPHONE[@]}" -only-testing:MeetingAlarmUITests/RingingInAppUITests \
        -parallel-testing-enabled NO -resultBundlePath "$OUT/iphone-ringing.xcresult"
      # The iPad has layouts of its own.
      xcrun simctl boot $IPAD_UDID 2>/dev/null
      xcrun simctl bootstatus $IPAD_UDID -b > /dev/null
      xcrun simctl privacy $IPAD_UDID grant calendar com.0xh4ck32.schedulesiren
      run iphone-ipad tests -scheme MeetingAlarm -destination "platform=iOS Simulator,id=$IPAD_UDID" -parallel-testing-enabled NO \
        -only-testing:MeetingAlarmUITests/SmokeUITests -only-testing:MeetingAlarmUITests/PauseUITests -resultBundlePath "$OUT/iphone-ipad.xcresult"
      xcrun xcresulttool merge "$OUT/iphone-e2e.xcresult" "$OUT/iphone-ringing.xcresult" "$OUT/iphone-ipad.xcresult" --output-path "$OUT/iphone-e2e-all.xcresult" > /dev/null
      result "iPhone app, unit" "$OUT/iphone-unit.xcresult" MeetingAlarm.app
      result "iPhone app, end to end" "$OUT/iphone-e2e-all.xcresult" MeetingAlarm.app
      result "iPhone widgets, unit" "$OUT/iphone-unit.xcresult" MeetingAlarmTests.xctest /MeetingAlarmWidget/
      result "Watch widgets, unit" "$OUT/iphone-unit.xcresult" MeetingAlarmTests.xctest /MeetingAlarmWatchWidget/ ;;
    watch)
      COVERAGE=YES DERIVED_DATA="$DATA" UNIT_RESULT_BUNDLE="$OUT/watch-unit.xcresult" RESULT_BUNDLE="$OUT/watch-e2e.xcresult" \
        run watch tools/watchtest.sh
      result "Watch app, unit" "$OUT/watch-unit.xcresult" MeetingAlarmWatch.app
      result "Watch app, end to end" "$OUT/watch-e2e.xcresult" MeetingAlarmWatch.app ;;
    mac)
      run mac-unit tests -scheme MeetingAlarmMac -destination platform=macOS -resultBundlePath "$OUT/mac-unit.xcresult"
      result "Mac app, unit" "$OUT/mac-unit.xcresult" "Schedule Siren.app"
      result "Mac widgets, unit" "$OUT/mac-unit.xcresult" MeetingAlarmMacTests.xctest /MeetingAlarmWidget/ ;;
    # Not part of "all": it needs a person at the Mac.
    mac-e2e)
      COVERAGE=YES DERIVED_DATA="$DATA" RESULT_BUNDLE="$OUT/mac-e2e.xcresult" run mac-e2e tools/mactest.sh
      result "Mac app, end to end" "$OUT/mac-e2e.xcresult" "Schedule Siren.app" ;;
    *) echo "Unknown part: $PART" >&2; exit 2 ;;
  esac
done
exit $FAILED
