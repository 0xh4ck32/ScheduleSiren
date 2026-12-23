// MeetingAlarmCore — pure, on-device planning logic for MeetingAlarm.
//
// This target deliberately contains NO platform imports (UIKit/EventKit/
// AlarmKit). App-target adapters implement the protocols defined here, which
// keeps every product rule unit-testable on the host with injected
// clocks, time zones, and fake calendar/alarm stores (PRD §9).
//
// Product logic is added test-first (RED→GREEN→REFACTOR); see
// docs/IMPLEMENTATION_PLAN.md Phase 2 for the slice order.