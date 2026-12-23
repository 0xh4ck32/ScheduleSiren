#!/bin/zsh
# Regenerate MeetingAlarm.xcodeproj from project.yml (XcodeGen).
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate
echo "Generated MeetingAlarm.xcodeproj"