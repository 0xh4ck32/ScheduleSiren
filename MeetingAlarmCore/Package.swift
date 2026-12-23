// swift-tools-version: 6.2
import PackageDescription

// Pure-logic core: domain types, eligibility/timing/reconciliation planning,
// and the protocols (calendar reading, alarm scheduling, clock, persistence,
// refresh) that app-target adapters implement. No UIKit, EventKit, or AlarmKit
// here — that isolation is what makes the whole rule set unit-testable on the
// host (PRD §9: mockable interfaces, injected time/time zones).
let package = Package(
    name: "MeetingAlarmCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v15),
        .watchOS(.v26),
    ],
    products: [
        .library(name: "MeetingAlarmCore", targets: ["MeetingAlarmCore"]),
    ],
    targets: [
        .target(name: "MeetingAlarmCore"),
        .testTarget(name: "MeetingAlarmCoreTests", dependencies: ["MeetingAlarmCore"]),
    ]
)