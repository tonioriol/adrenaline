import Foundation

public struct MacOSLockPolicy: Equatable {
    public var requiresPassword: Bool

    public init(requiresPassword: Bool) {
        self.requiresPassword = requiresPassword
    }
}

public protocol MacOSLockPolicyReading: AnyObject {
    func currentPolicy() throws -> MacOSLockPolicy
}

/// Reads the live "Require password after screen saver begins or display is turned off" setting.
/// The `com.apple.screensaver askForPassword` default is stale on modern macOS (it stays 1 after the
/// setting is turned off), so `sysadminctl -screenLock status` is the source of truth.
public final class MacOSLockPolicyReader: MacOSLockPolicyReading {
    private let setting: ScreenLockSettingControlling

    public init(setting: ScreenLockSettingControlling = SysadminctlScreenLockSetting()) {
        self.setting = setting
    }

    public func currentPolicy() throws -> MacOSLockPolicy {
        MacOSLockPolicy(requiresPassword: try setting.currentDelay() != .off)
    }
}
