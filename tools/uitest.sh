#!/bin/bash
# UI test harness with parallel os_log capture (docs/TESTING.md).
#
# Usage: tools/uitest.sh [simulator-udid]
#   Default simulator: iPhone 17 Pro (iOS 26.0), UDID
#   6843A3AF-DE95-470D-A6A6-86F841C552C3.
#
# Captures the app's sanitized os_log (subsystem com.0xh4ck32.schedulesiren)
# while the suite runs, so counts/decisions can be verified alongside
# UI assertions. Test results: /tmp/ma-uitest.xcresult.
set -uo pipefail
cd "$(dirname "$0")/.."

SIM_UDID="${1:-6843A3AF-DE95-470D-A6A6-86F841C552C3}"
LOGFILE="${LOGFILE:-/tmp/ma-uitest-logs.txt}"
RESULT_BUNDLE="${RESULT_BUNDLE:-/tmp/ma-uitest.xcresult}"

echo "==> Booting simulator $SIM_UDID"
# ERASE by default: run 1 of a fresh suite may DENY system permissions
# (sticky TCC state — later runs then get silent denials with no alert to
# handle). Erasing guarantees deterministic first-run permission prompts.
# NOTE: `simctl erase` refuses a booted device — shut down first.
# Skip with ERASE=0 tools/uitest.sh when state continuity is wanted.
if [ "${ERASE:-1}" = "1" ]; then
  echo "==> Erasing simulator (deterministic permission state)"
  xcrun simctl shutdown "$SIM_UDID" 2>/dev/null || true
  xcrun simctl erase "$SIM_UDID"
fi
xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SIM_UDID" -b

# Calendar access: grant deterministically via simctl (no system prompt —
# prompts are the flaky part; the in-app grant flow is trivial system UI).
# AlarmKit has no simctl privacy service, so its prompt is handled by the
# suite's interruption monitor + direct-alert fallback instead.
xcrun simctl privacy "$SIM_UDID" grant calendar com.0xh4ck32.schedulesiren 2>/dev/null || true

echo "==> Running MeetingAlarmUITests"
rm -rf "$RESULT_BUNDLE"
xcodebuild test \
  -project MeetingAlarm.xcodeproj \
  -scheme MeetingAlarm \
  -destination "platform=iOS Simulator,id=$SIM_UDID" \
  -only-testing:MeetingAlarmUITests \
  -resultBundlePath "$RESULT_BUNDLE"
STATUS=$?

# Post-hoc log extraction from the simulator's persisted trace — robust
# (a background `log stream` process can die mid-run and silently capture
# nothing; the trace records regardless). --last covers the run window.
echo "==> Extracting app logs (subsystem com.0xh4ck32.schedulesiren) -> $LOGFILE"
rm -f "$LOGFILE"
xcrun simctl spawn "$SIM_UDID" log show \
  --last "${LOG_WINDOW:-30m}" \
  --predicate 'subsystem == "com.0xh4ck32.schedulesiren"' \
  --style compact > "$LOGFILE" 2>/dev/null

echo "==> xcodebuild exit: $STATUS"
if [ -f "$LOGFILE" ]; then
  echo "==> App logs: $LOGFILE ($(wc -l < "$LOGFILE" | tr -d ' ') lines)"
fi
exit $STATUS