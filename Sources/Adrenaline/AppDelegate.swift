import AppKit
import AdrenalineCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let crashReopener = CrashReopener()
    private var preferences: PreferencesStore?
    private var menuBarController: MenuBarController?
    private var coordinator: AppCoordinator?
    private var lidEventSoundController: LidEventSoundController?
    private var lidCloseLockResponder: LidCloseLockResponder?
    private var stayUnlockedController: StayUnlockedController?
    private var updater: SparkleUpdaterController?
    private var holdController: HoldController?
    private var holdSocketServer: HoldSocketServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        crashReopener.start()
        let preferences = PreferencesStore()
        let state = AppState()
        let awake = AwakeController()
        let lidClose = LidCloseController()
        let coordinator = AppCoordinator(
            state: state,
            awakeController: awake,
            lidCloseController: lidClose,
            preferences: preferences
        )
        let lidStateMonitor = LidStateMonitor()
        let soundPlayer = SystemSoundPlayer(preferences: preferences)
        let screenLocker = LoginFrameworkScreenLocker()
        let lockPolicyReader = MacOSLockPolicyReader()

        let lidEventSoundController = LidEventSoundController(
            state: state,
            monitor: lidStateMonitor,
            soundPlayer: soundPlayer,
            preferences: preferences
        )
        let stayUnlockedController = StayUnlockedController(
            state: state,
            preferences: preferences,
            setting: SysadminctlScreenLockSetting(),
            passwordStore: KeychainPasswordStore(),
            requestPassword: LoginPasswordPrompt.run
        )
        let lidCloseLockResponder = LidCloseLockResponder(
            state: state,
            monitor: lidStateMonitor,
            screenLocker: screenLocker,
            preferences: preferences,
            policyReader: lockPolicyReader,
            awakeController: awake,
            stayUnlockedDelay: { [weak stayUnlockedController] in stayUnlockedController?.originalDelay },
            displaySleeper: PmsetDisplaySleeper()
        )

        let updater = SparkleUpdaterController()
        updater.onRelaunch = { [crashReopener] in crashReopener.updating() }
        updater.onCycleEnd = { [crashReopener] in crashReopener.updateEnded() }
        let diskTypeDetector = DiskTypeDetector()

        self.preferences = preferences
        self.coordinator = coordinator
        self.lidEventSoundController = lidEventSoundController
        self.lidCloseLockResponder = lidCloseLockResponder
        self.stayUnlockedController = stayUnlockedController
        self.updater = updater
        let holdController = HoldController(state: state, coordinator: coordinator, mode: preferences.activationMode)
        self.menuBarController = MenuBarController(
            state: state,
            coordinator: coordinator,
            preferences: preferences,
            holds: holdController,
            launchAtLoginController: LaunchAtLoginController(),
            updater: updater,
            diskTypeDetector: diskTypeDetector
        )

        let holdSocketServer = HoldSocketServer(holds: holdController, state: state)
        do {
            try holdSocketServer.start()
        } catch {
            NSLog("Adrenaline: hold socket unavailable: \(error.localizedDescription)")
        }
        self.holdController = holdController
        self.holdSocketServer = holdSocketServer

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
            lidCloseLockResponder.displayDidSleep()
        }
        workspaceCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            lidCloseLockResponder.displayDidWake()
        }

        if preferences.activationMode != .on {
            // Puts back a lock setting left changed by a crash.
            stayUnlockedController.apply()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        crashReopener.quitting()
        guard let coordinator else { return .terminateNow }
        stayUnlockedController?.prepareForTermination()
        coordinator.shutdownCleanup {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
