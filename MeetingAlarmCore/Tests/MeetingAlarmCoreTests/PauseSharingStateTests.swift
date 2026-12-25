import Foundation
import Testing
@testable import MeetingAlarmCore

private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
private func pause(_ isPaused: Bool = true, until: Date? = nil, made: Double, by source: DeviceKind = .mac) -> SharedPause {
    SharedPause(isPaused: isPaused, until: until, changedAt: at(made), source: source)
}

struct PauseSharingStateTests {
    var state = PauseSharingState()

    @Test mutating func theLatestChangeWins() {
        state.change(isPaused: true, until: nil, source: .iPhone, now: at(0))
        let older = pause(false, made: -5), newer = pause(false, made: 5)
        #expect(state.receive(older, now: at(1)) == .send(state.current!))
        #expect(state.receive(newer, now: at(6)) == .apply(newer))
        #expect(state.current == newer && !state.isUnsent)
    }

    @Test mutating func nothingIsSentBeforeTheFirstChange() {
        #expect(state.receive(nil, now: at(0)) == .nothing)
    }

    @Test mutating func aDeviceUpdatedLaterTakesOverTheSharedState() {
        let shared = pause(made: -1000)
        #expect(state.receive(shared, now: at(0)) == .apply(shared))
        #expect(state.receive(shared, now: at(1)) == .nothing)
    }

    @Test mutating func aChangeMadeOfflineIsSentLater() {
        state.change(isPaused: true, until: nil, source: .iPad, now: at(0))
        #expect(state.receive(nil, now: at(600)) == .send(state.current!))
        state.sent(state.current!, receivedAt: at(600))
        #expect(!state.isUnsent && state.receive(state.current, now: at(601)) == .nothing)
    }

    @Test mutating func aPauseThatIsOverIsNotSent() {
        state.change(isPaused: true, until: at(60), source: .iPad, now: at(0))
        let shared = pause(false, made: -10)
        #expect(state.receive(shared, now: at(61)) == .apply(shared))
    }

    /// Otherwise the old pause without an end would come back.
    @Test mutating func aPauseThatIsOverStillReplacesAnOlderOneWithoutEnd() {
        let old = pause(made: -10)
        _ = state.receive(old, now: at(-9))
        state.change(isPaused: true, until: at(60), source: .iPad, now: at(0))
        #expect(state.receive(old, now: at(61)) == .send(state.current!))
        #expect(!state.current!.isActive(at: at(61)))
    }

    @Test func aTimedPauseEndsByItselfAndArrivesTooLateWithoutEffect() {
        #expect(pause(until: at(60), made: 0).isActive(at: at(59)))
        #expect(!pause(until: at(60), made: 0).isActive(at: at(60)))
        #expect(pause(made: 0).isActive(at: at(100_000)))
        #expect(!pause(false, made: 0).isActive(at: at(1)))
    }

    @Test mutating func aClockThatIsAheadCountsFromWhenICloudReceivedIt() {
        let early = pause(made: 120).received(at: at(0))
        #expect(early.changedAt == at(0))
        #expect(pause(made: -3).received(at: at(0)).changedAt == at(-3))
        _ = state.receive(early, now: at(1))
        state.change(isPaused: false, until: nil, source: .iPhone, now: at(5))
        #expect(state.receive(early, now: at(6)) == .send(state.current!))
    }

    @Test mutating func aClockThatIsBehindDoesNotLoseTheNewestChange() {
        let shared = pause(made: 0)
        _ = state.receive(shared, now: at(0))
        state.change(isPaused: false, until: nil, source: .iPhone, now: at(-10))
        #expect(state.current!.isNewer(than: shared))
    }

    @Test mutating func aResumeRemembersHowLongThePauseWouldHaveLasted() {
        state.change(isPaused: true, until: at(60), source: .iPhone, now: at(0))
        state.change(isPaused: false, until: nil, source: .iPhone, now: at(1))
        #expect(state.current!.until == at(60) && !state.current!.isPaused)
    }

    @Test mutating func anAnswerThatGotLostIsRecognized() {
        state.change(isPaused: true, until: nil, source: .iPhone, now: at(0))
        #expect(state.receive(state.current!.received(at: at(1)), now: at(2)) == .nothing)
        #expect(!state.isUnsent)
    }

    @Test mutating func aChangeMadeWhileSendingStaysUnsent() {
        state.change(isPaused: true, until: nil, source: .iPhone, now: at(0))
        let first = state.current!
        state.change(isPaused: false, until: nil, source: .iPhone, now: at(1))
        state.sent(first, receivedAt: at(2))
        #expect(state.isUnsent && !state.current!.isPaused)
    }

    @Test mutating func anotherAccountStartsEmpty() {
        state.change(isPaused: true, until: nil, source: .iPhone, now: at(0))
        state.use(account: "a")
        #expect(state.isUnsent, "Made before the first contact")
        let id = state.deviceID
        state.prepared()
        state.use(account: "a")
        #expect(state.current != nil && state.isPrepared)
        state.use(account: "b")
        #expect(state.current == nil && !state.isUnsent && !state.isPrepared && state.deviceID == id)
    }

    /// Two devices, every pair of: kinds of both changes, their order,
    /// clock error, and who was offline. Both must agree in the end, on the
    /// change the person made last.
    @Test(arguments: [Double?.none, 30, 5000], [Double?.none, 30, 5000])
    func twoDevicesAlwaysAgree(firstEnd: Double?, secondEnd: Double?) {
        for (firstPaused, secondPaused) in [(true, true), (true, false), (false, true)] {
            for clockError in [-20.0, 0, 20] {
                for isOffline in [true, false] {
                    var a = PauseSharingState(), b = PauseSharingState(), cloud: SharedPause?
                    func meet(_ device: inout PauseSharingState, _ time: Double) {
                        if case .send(let pause) = device.receive(cloud, now: at(time)) {
                            cloud = pause.received(at: at(time))
                            device.sent(pause, receivedAt: at(time))
                        }
                    }
                    a.change(isPaused: firstPaused, until: firstEnd.map(at), source: .iPhone, now: at(0))
                    meet(&a, 0.1)
                    meet(&b, 0.2)
                    b.change(isPaused: secondPaused, until: secondEnd.map(at), source: .mac, now: at(5 + clockError))
                    let last = b.current!
                    meet(&b, isOffline ? 100 : 5.1)
                    meet(&a, 101)
                    meet(&b, 102)
                    #expect(a.current == b.current)
                    #expect(a.current!.isActive(at: at(103)) == last.isActive(at: at(103)),
                            "\(firstPaused) \(secondPaused) \(clockError) \(isOffline)")
                }
            }
        }
    }
}
