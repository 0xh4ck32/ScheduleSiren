import Testing

// Harness validation (not product logic): proves `swift test` runs this
// package's test target on the host, which is the fast TDD loop for
// MeetingAlarmCore. Product tests follow the RED→GREEN→REFACTOR cycle.
@Test func hostTestHarnessIsWired() {
    #expect(1 + 1 == 2)
}