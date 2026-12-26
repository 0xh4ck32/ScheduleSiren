import Foundation
import Testing
@testable import MeetingAlarmCore

private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
private let day = 24.0 * 60

struct PauseOverviewTests {
    let pause = SharedPause(isPaused: true, until: nil, changedAt: at(0), source: .iPhone)
    let resume = SharedPause(isPaused: false, until: nil, changedAt: at(0), source: .iPhone)

    func device(_ kind: DeviceKind = .iPad, confirmed: SharedPause? = nil, seen: Double = -10, watch: Bool = false) -> SharedDevice {
        SharedDevice(id: UUID(), kind: kind, hasWatch: watch, confirmed: confirmed, alarmsUntil: at(seen + 7 * day), seenAt: at(seen))
    }

    func overview(_ change: SharedPause, own: SharedDevice? = nil, others: [SharedDevice], now: Double) -> PauseOverview {
        var state = PauseSharingState()
        _ = state.receive(change, now: at(now))
        state.update(others: others)
        return PauseOverview(state: state, own: own ?? device(.iPhone, confirmed: change, watch: true), now: at(now))
    }

    @Test func everyDeviceShowsWhatItConfirmed() {
        let result = overview(pause, others: [device(.mac, confirmed: pause), device(.iPad)], now: 2)
        #expect(result.devices.map(\.label) == ["iPhone, paused", "Apple Watch, paused", "iPad, may still ring", "Mac, paused"])
        #expect(result.explanation == "iPad may still ring. Open Schedule Siren there to pause it.")
        #expect(result.ringingWarning == result.explanation)
        #expect(result.stuckTitle == nil && !result.waits)
    }

    @Test func aDeviceHasOneMinuteToAnswer() {
        #expect(PauseOverview.sign(of: device(), after: pause, now: at(0.9)) == .waiting)
        #expect(PauseOverview.sign(of: device(), after: pause, now: at(1)) == .mayRing)
        #expect(PauseOverview.sign(of: device(confirmed: pause), after: resume, now: at(0.9)) == .waiting)
        let result = overview(pause, others: [device(.iPad), device(.mac)], now: 0.5)
        #expect(result.waits && result.explanation == "Waiting for iPad and Mac.")
    }

    @Test func aDeviceWithoutAlarmsLeavesAfterSevenDays() {
        #expect(PauseOverview.sign(of: device(seen: 0), after: pause, now: at(6.9 * day)) == .mayRing)
        #expect(PauseOverview.sign(of: device(seen: 0), after: pause, now: at(7.1 * day)) == nil)
    }

    @Test func aDeviceThatMayStillBePausedStaysForThirtyDays() {
        let stuck = device(confirmed: pause, seen: 0)
        #expect(PauseOverview.sign(of: stuck, after: resume, now: at(29.9 * day)) == .mayBePaused)
        #expect(PauseOverview.sign(of: stuck, after: resume, now: at(30.1 * day)) == nil)
    }

    @Test func theCardStaysUntilEveryDeviceResumed() {
        let one = overview(resume, others: [device(.iPad, confirmed: pause), device(.mac, confirmed: resume)], now: 5)
        #expect(one.stuckTitle == "iPad may still be paused")
        #expect(one.stuckAdvice == "Open Schedule Siren there to resume its alarms.")
        #expect(one.devices.map(\.sign) == [.ringing, .ringing, .mayBePaused, .ringing])
        let two = overview(resume, others: [device(.iPad, confirmed: pause), device(.mac, confirmed: pause)], now: 5)
        #expect(two.stuckTitle == "iPad and Mac may still be paused")
        #expect(two.stuckAdvice == "Open Schedule Siren on each of them to resume their alarms.")
        #expect(overview(resume, others: [device(confirmed: resume)], now: 5).stuckTitle == nil)
    }

    /// It may have applied the pause and lost the connection before saying so.
    @Test func aDeviceThatNeverAnsweredMayBePausedOnlyWhileThePauseWouldLast() {
        let short = SharedPause(isPaused: false, until: at(60), changedAt: at(0), source: .iPhone)
        #expect(PauseOverview.sign(of: device(), after: short, now: at(30)) == .mayBePaused)
        #expect(PauseOverview.sign(of: device(), after: short, now: at(61)) == .ringing)
    }

    @Test func aDeviceStuckInAnOlderPause() {
        let timed = SharedPause(isPaused: true, until: at(60), changedAt: at(10), source: .iPhone)
        let stuck = device(confirmed: pause)
        #expect(PauseOverview.sign(of: stuck, after: timed, now: at(30)) == .paused, "Silent for longer than asked")
        #expect(PauseOverview.sign(of: stuck, after: timed, now: at(60.5)) == .waiting)
        #expect(PauseOverview.sign(of: stuck, after: timed, now: at(62)) == .mayBePaused)
        let shorter = SharedPause(isPaused: true, until: at(20), changedAt: at(-5), source: .iPhone)
        #expect(PauseOverview.sign(of: device(confirmed: shorter), after: timed, now: at(12)) == .mayRing)
        #expect(PauseOverview.sign(of: device(confirmed: shorter), after: pause, now: at(12)) == .mayRing)
        #expect(PauseOverview.sign(of: device(), after: timed, now: at(62)) == .ringing, "It ended by itself")
    }

    @Test func devicesOfOneKindAreNumbered() {
        let result = overview(pause, others: [device(.iPad), device(.iPad)], now: 5)
        #expect(result.devices.map(\.name) == ["iPhone", "Apple Watch", "iPad", "iPad 2"])
        #expect(result.explanation == "iPad and iPad 2 may still ring. Open Schedule Siren on each of them to pause it.")
    }

    @Test func thePauseNamesWhereItWasMade() {
        let mac = SharedPause(isPaused: true, until: nil, changedAt: at(0), source: .mac)
        let result = overview(mac, others: [device(.mac, confirmed: mac)], now: 5)
        #expect(result.source == .mac && result.explanation == "Paused on your Mac. All your devices are paused.")
        let watch = SharedPause(isPaused: true, until: nil, changedAt: at(0), source: .watch)
        #expect(overview(watch, others: [device(confirmed: watch)], now: 5).source == nil, "The Watch goes with this iPhone")
        let own = device(.mac, confirmed: watch)
        #expect(overview(watch, own: own, others: [device(.iPhone, confirmed: watch, watch: true)], now: 5).source == .watch)
    }

    @Test func aSingleDeviceShowsNoIcons() {
        #expect(overview(pause, others: [], now: 5).devices.isEmpty)
        #expect(PauseOverview(state: PauseSharingState(), own: device(.iPhone), now: at(0)).devices.isEmpty)
    }

    @Test func thisDeviceIsListedEvenWhenItsCheckFailed() {
        let own = device(.iPhone, confirmed: nil, seen: -8 * day)
        #expect(overview(pause, own: own, others: [device(confirmed: pause)], now: 5).devices.first?.sign == .mayRing)
    }
}
