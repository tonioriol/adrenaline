import Foundation
import os.log

/// Handles what the screen does when the lid closes while Adrenaline is on:
/// the display is always allowed to sleep (a lit panel inside a closed lid is useless),
/// and the Mac locks like native macOS unless "Stay unlocked when lid is closed" is in effect.
/// While staying unlocked, the macOS password setting is off, so when the display sleeps with
/// the lid open this locks the Mac itself after the user's own delay: only a closed lid stays unlocked.
public final class LidCloseLockResponder {
    private static let log = OSLog(subsystem: "com.tonioriol.adrenaline", category: "LidCloseLockResponder")

    private let state: AppState
    private let monitor: LidStateMonitoring
    private let screenLocker: ScreenLocking
    private let preferences: PreferencesProviding
    private let policyReader: MacOSLockPolicyReading
    private let awakeController: AwakeControlling?
    /// The user's own lock delay that "Stay unlocked" turned off; nil when not staying unlocked.
    private let stayUnlockedDelay: () -> ScreenLockDelay?
    private let displaySleeper: DisplaySleeping?
    private var pendingIdleLock: DispatchWorkItem?

    public init(
        state: AppState,
        monitor: LidStateMonitoring,
        screenLocker: ScreenLocking,
        preferences: PreferencesProviding,
        policyReader: MacOSLockPolicyReading,
        awakeController: AwakeControlling? = nil,
        stayUnlockedDelay: @escaping () -> ScreenLockDelay? = { nil },
        displaySleeper: DisplaySleeping? = nil
    ) {
        self.state = state
        self.monitor = monitor
        self.screenLocker = screenLocker
        self.preferences = preferences
        self.policyReader = policyReader
        self.awakeController = awakeController
        self.stayUnlockedDelay = stayUnlockedDelay
        self.displaySleeper = displaySleeper

        let existing = monitor.onLidStateChange
        monitor.onLidStateChange = { [weak self] lidState in
            existing?(lidState)
            self?.handle(lidState)
        }
    }

    private func handle(_ lidState: LidState) {
        guard state.isActive else { return }

        switch lidState {
        case .closed:
            setDisplaySleepPrevented(false)
            lockOnLidCloseIfNeeded()
            // With system sleep disabled, closing the lid does not turn the panel off by itself.
            displaySleeper?.sleepDisplayNow()
        case .open:
            setDisplaySleepPrevented(preferences.preventDisplaySleep)
        }
    }

    /// Call when the displays go to sleep.
    public func displayDidSleep() {
        guard state.isActive, monitor.currentLidState != .closed, let delay = stayUnlockedDelay() else { return }
        switch delay {
        case .off:
            return
        case .immediate:
            lock()
        case let .seconds(seconds):
            let work = DispatchWorkItem { [weak self] in self?.lock() }
            pendingIdleLock = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
        }
    }

    /// Call when the displays wake: the user came back before the lock delay ran out.
    public func displayDidWake() {
        pendingIdleLock?.cancel()
        pendingIdleLock = nil
    }

    private func setDisplaySleepPrevented(_ prevented: Bool) {
        do {
            try awakeController?.setPreventDisplaySleep(prevented)
        } catch {
            os_log(
                "Display sleep assertion update failed: %{public}s",
                log: Self.log,
                type: .error,
                error.localizedDescription
            )
        }
    }

    private func lockOnLidCloseIfNeeded() {
        guard stayUnlockedDelay() == nil else { return }

        do {
            let policy = try policyReader.currentPolicy()
            guard policy.requiresPassword else { return }
            try screenLocker.lock()
        } catch {
            os_log(
                "Lid-close lock failed: %{public}s",
                log: Self.log,
                type: .error,
                error.localizedDescription
            )
        }
    }

    private func lock() {
        pendingIdleLock = nil
        do {
            try screenLocker.lock()
        } catch {
            os_log(
                "Display-sleep lock failed: %{public}s",
                log: Self.log,
                type: .error,
                error.localizedDescription
            )
        }
    }
}

public protocol DisplaySleeping: AnyObject {
    func sleepDisplayNow()
}

/// Turns the display off immediately via `pmset displaysleepnow` (no root needed).
public final class PmsetDisplaySleeper: DisplaySleeping {
    public init() {}

    public func sleepDisplayNow() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        try? process.run()
    }
}
