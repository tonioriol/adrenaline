import XCTest
@testable import AdrenalineCore

final class MacOSLockPolicyReaderTests: XCTestCase {
    func testScreenLockOffDoesNotRequirePassword() throws {
        // The reported failure: macOS screen lock is off while com.apple.screensaver askForPassword still reads 1.
        let reader = MacOSLockPolicyReader(setting: StubScreenLockSetting(result: .success(.off)))

        XCTAssertFalse(try reader.currentPolicy().requiresPassword)
    }

    func testImmediateDelayRequiresPassword() throws {
        let reader = MacOSLockPolicyReader(setting: StubScreenLockSetting(result: .success(.immediate)))

        XCTAssertTrue(try reader.currentPolicy().requiresPassword)
    }

    func testTimedDelayRequiresPassword() throws {
        let reader = MacOSLockPolicyReader(setting: StubScreenLockSetting(result: .success(.seconds(300))))

        XCTAssertTrue(try reader.currentPolicy().requiresPassword)
    }

    func testUnreadableStatusThrows() {
        let reader = MacOSLockPolicyReader(
            setting: StubScreenLockSetting(result: .failure(ScreenLockSettingError.statusUnreadable("boom")))
        )

        XCTAssertThrowsError(try reader.currentPolicy())
    }
}

private final class StubScreenLockSetting: ScreenLockSettingControlling {
    let result: Result<ScreenLockDelay, Error>

    init(result: Result<ScreenLockDelay, Error>) {
        self.result = result
    }

    func currentDelay() throws -> ScreenLockDelay {
        try result.get()
    }

    func setDelay(_ delay: ScreenLockDelay, password: String) throws {}
}
