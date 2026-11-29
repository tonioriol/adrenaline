import XCTest
@testable import AdrenalineCore

private final class FakeLidStateMonitor: LidStateMonitoring {
    var onLidStateChange: ((LidState) -> Void)?
    private(set) var isMonitoring = false
    var currentLidState: LidState?

    func start() throws { isMonitoring = true }
    func stop() { isMonitoring = false }
    func emit(_ lidState: LidState) {
        currentLidState = lidState
        onLidStateChange?(lidState)
    }
}

private final class FakeScreenLocker: ScreenLocking {
    private(set) var lockCallCount = 0
    var lockError: Error?

    func lock() throws {
        lockCallCount += 1
        if let lockError { throw lockError }
    }
}

private final class FakePreferencesStore: PreferencesProviding {
    var preventDisplaySleep: Bool = true
    var preventLidCloseSleep: Bool = false
    var preventDiskSleep: Bool = true
    var playLidEventSounds: Bool = true
    var overrideSystemVolumeForLidEventSounds: Bool = true
    var stayUnlockedWithLidClosed: Bool = false
    var lidClosePreventionConfirmed: Bool = false

    func snapshot() -> PreferencesSnapshot {
        PreferencesSnapshot(
            preventDisplaySleep: preventDisplaySleep,
            preventLidCloseSleep: preventLidCloseSleep,
            preventDiskSleep: preventDiskSleep,
            playLidEventSounds: playLidEventSounds,
            overrideSystemVolumeForLidEventSounds: overrideSystemVolumeForLidEventSounds
        )
    }
}

private final class FakeLockPolicyReader: MacOSLockPolicyReading {
    private(set) var readCallCount = 0
    var policy = MacOSLockPolicy(requiresPassword: true)
    var error: Error?

    func currentPolicy() throws -> MacOSLockPolicy {
        readCallCount += 1
        if let error { throw error }
        return policy
    }
}

private final class FakeDisplayAwakeController: AwakeControlling {
    private(set) var displayCalls: [Bool] = []
    func enable() throws {}
    func enable(preventDisplaySleep: Bool) throws {}
    func setPreventDisplaySleep(_ enabled: Bool) throws { displayCalls.append(enabled) }
    func disable() {}
}

private final class FakeDisplaySleeper: DisplaySleeping {
    private(set) var sleepCount = 0
    func sleepDisplayNow() { sleepCount += 1 }
}

private struct TestError: Error {}

final class LidCloseLockResponderTests: XCTestCase {
    private func makeResponder(
        isActive: Bool,
        preventDisplaySleep: Bool,
        preventLid: Bool,
        policy: MacOSLockPolicy = MacOSLockPolicy(requiresPassword: true)
    ) -> (
        state: AppState,
        monitor: FakeLidStateMonitor,
        locker: FakeScreenLocker,
        prefs: FakePreferencesStore,
        policyReader: FakeLockPolicyReader,
        responder: LidCloseLockResponder
    ) {
        let state = AppState(isActive: isActive)
        let monitor = FakeLidStateMonitor()
        let locker = FakeScreenLocker()
        let prefs = FakePreferencesStore()
        prefs.preventDisplaySleep = preventDisplaySleep
        prefs.preventLidCloseSleep = preventLid
        let policyReader = FakeLockPolicyReader()
        policyReader.policy = policy
        let responder = LidCloseLockResponder(
            state: state,
            monitor: monitor,
            screenLocker: locker,
            preferences: prefs,
            policyReader: policyReader
        )
        return (state, monitor, locker, prefs, policyReader, responder)
    }

    func testInactiveStateDoesNotReadPolicyOrLock() {
        let setup = makeResponder(isActive: false, preventDisplaySleep: false, preventLid: false)
        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 0)
        XCTAssertEqual(setup.locker.lockCallCount, 0)
        _ = setup.responder
    }

    func testPreventDisplaySleepOnStillLocksOnLidClose() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: true, preventLid: true)
        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 1)
        XCTAssertEqual(setup.locker.lockCallCount, 1)
        _ = setup.responder
    }

    func testStayingUnlockedSkipsLock() {
        let state = AppState(isActive: true)
        let monitor = FakeLidStateMonitor()
        let locker = FakeScreenLocker()
        let policyReader = FakeLockPolicyReader()
        let responder = LidCloseLockResponder(
            state: state,
            monitor: monitor,
            screenLocker: locker,
            preferences: FakePreferencesStore(),
            policyReader: policyReader,
            stayUnlockedDelay: { .immediate }
        )

        monitor.emit(.closed)

        XCTAssertEqual(policyReader.readCallCount, 0)
        XCTAssertEqual(locker.lockCallCount, 0)
        _ = responder
    }

    func testLidCloseReleasesDisplayAssertionAndOpenRestoresPreference() {
        let state = AppState(isActive: true)
        let monitor = FakeLidStateMonitor()
        let awake = FakeDisplayAwakeController()
        let prefs = FakePreferencesStore()
        prefs.preventDisplaySleep = true
        let responder = LidCloseLockResponder(
            state: state,
            monitor: monitor,
            screenLocker: FakeScreenLocker(),
            preferences: prefs,
            policyReader: FakeLockPolicyReader(),
            awakeController: awake
        )

        monitor.emit(.closed)
        monitor.emit(.open)
        prefs.preventDisplaySleep = false
        monitor.emit(.closed)
        monitor.emit(.open)

        XCTAssertEqual(awake.displayCalls, [false, true, false, false])
        _ = responder
    }

    func testRequirePasswordEnabledLocksImmediatelyWhenLidClosePreventionIsOff() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: false, preventLid: false)
        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 1)
        XCTAssertEqual(setup.locker.lockCallCount, 1)
        _ = setup.responder
    }

    func testRequirePasswordEnabledLocksImmediatelyWhenLidClosePreventionIsOn() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: false, preventLid: true)
        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 1)
        XCTAssertEqual(setup.locker.lockCallCount, 1)
        _ = setup.responder
    }

    func testRequirePasswordDisabledDoesNotLock() {
        let setup = makeResponder(
            isActive: true,
            preventDisplaySleep: false,
            preventLid: false,
            policy: MacOSLockPolicy(requiresPassword: false)
        )

        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 1)
        XCTAssertEqual(setup.locker.lockCallCount, 0)
        _ = setup.responder
    }

    func testPolicyReadErrorDoesNotLockOrMutateState() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: false, preventLid: false)
        setup.policyReader.error = TestError()

        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.policyReader.readCallCount, 1)
        XCTAssertEqual(setup.locker.lockCallCount, 0)
        XCTAssertTrue(setup.state.isActive)
        XCTAssertNil(setup.state.lastErrorMessage)
        _ = setup.responder
    }

    func testLockerThrowingDoesNotCrashOrMutateState() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: false, preventLid: false)
        setup.locker.lockError = TestError()

        setup.monitor.emit(.closed)

        XCTAssertEqual(setup.locker.lockCallCount, 1)
        XCTAssertTrue(setup.state.isActive)
        XCTAssertNil(setup.state.lastErrorMessage)
        _ = setup.responder
    }

    func testExistingLidStateCallbackIsPreservedBeforeResponderLocks() {
        let state = AppState(isActive: true)
        let monitor = FakeLidStateMonitor()
        let locker = FakeScreenLocker()
        let prefs = FakePreferencesStore()
        prefs.preventDisplaySleep = false
        prefs.preventLidCloseSleep = false
        let policyReader = FakeLockPolicyReader()
        var forwardedStates: [LidState] = []
        monitor.onLidStateChange = { forwardedStates.append($0) }
        let responder = LidCloseLockResponder(
            state: state,
            monitor: monitor,
            screenLocker: locker,
            preferences: prefs,
            policyReader: policyReader
        )

        monitor.emit(.closed)

        XCTAssertEqual(forwardedStates, [.closed])
        XCTAssertEqual(policyReader.readCallCount, 1)
        XCTAssertEqual(locker.lockCallCount, 1)
        _ = responder
    }

    func testLidCloseSleepsDisplayAndLidOpenDoesNot() {
        let state = AppState(isActive: true)
        let monitor = FakeLidStateMonitor()
        let sleeper = FakeDisplaySleeper()
        let responder = LidCloseLockResponder(
            state: state,
            monitor: monitor,
            screenLocker: FakeScreenLocker(),
            preferences: FakePreferencesStore(),
            policyReader: FakeLockPolicyReader(),
            displaySleeper: sleeper
        )

        monitor.emit(.closed)
        monitor.emit(.open)

        XCTAssertEqual(sleeper.sleepCount, 1)
        _ = responder
    }

    private func makeStayingUnlocked(
        delay: ScreenLockDelay?,
        lid: LidState
    ) -> (locker: FakeScreenLocker, responder: LidCloseLockResponder) {
        let monitor = FakeLidStateMonitor()
        monitor.currentLidState = lid
        let locker = FakeScreenLocker()
        let responder = LidCloseLockResponder(
            state: AppState(isActive: true),
            monitor: monitor,
            screenLocker: locker,
            preferences: FakePreferencesStore(),
            policyReader: FakeLockPolicyReader(),
            stayUnlockedDelay: { delay }
        )
        return (locker, responder)
    }

    func testStayingUnlockedLocksWhenDisplaySleepsWithLidOpen() {
        let setup = makeStayingUnlocked(delay: .immediate, lid: .open)
        setup.responder.displayDidSleep()
        XCTAssertEqual(setup.locker.lockCallCount, 1)
    }

    func testStayingUnlockedDoesNotLockWhenDisplaySleepsWithLidClosed() {
        let setup = makeStayingUnlocked(delay: .immediate, lid: .closed)
        setup.responder.displayDidSleep()
        XCTAssertEqual(setup.locker.lockCallCount, 0)
    }

    func testDisplaySleepLeavesLockingToMacOSWhenNotStayingUnlocked() {
        let setup = makeStayingUnlocked(delay: nil, lid: .open)
        setup.responder.displayDidSleep()
        XCTAssertEqual(setup.locker.lockCallCount, 0)
    }

    func testDelayedDisplaySleepLockIsCancelledByWakeAndRunsOtherwise() {
        let setup = makeStayingUnlocked(delay: .seconds(1), lid: .open)
        setup.responder.displayDidSleep()
        XCTAssertEqual(setup.locker.lockCallCount, 0)
        setup.responder.displayDidWake()
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        XCTAssertEqual(setup.locker.lockCallCount, 0)

        setup.responder.displayDidSleep()
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        XCTAssertEqual(setup.locker.lockCallCount, 1)
    }

    func testLidOpenDoesNotReadPolicyOrLock() {
        let setup = makeResponder(isActive: true, preventDisplaySleep: false, preventLid: false)

        setup.monitor.emit(.open)

        XCTAssertEqual(setup.policyReader.readCallCount, 0)
        XCTAssertEqual(setup.locker.lockCallCount, 0)
        _ = setup.responder
    }
}
