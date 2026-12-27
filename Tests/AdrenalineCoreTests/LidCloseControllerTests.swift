import XCTest
@testable import AdrenalineCore

private final class FakePrivilegedHelperClient: PrivilegedHelperClientProtocol {
    var installedVersion: Int?
    var installed: Bool { installedVersion == AdrenalineHelperConstants.helperVersion }
    /// Set to leave the password prompt unanswered; call it to answer.
    var holdsInstall = false
    var answerInstall: (() -> Void)?
    var enabled = false
    var installCallCount = 0
    var enableCallCount = 0
    var disableCallCount = 0
    var statusCallCount = 0
    var installError: Error?
    var enableError: Error?
    var disableError: Error?

    func helperVersion(completion: @escaping (Result<Int, Error>) -> Void) {
        completion(installedVersion.map { .success($0) } ?? .failure(TestError(errorDescription: "no helper")))
    }

    func installHelper(completion: @escaping (Error?) -> Void) {
        installCallCount += 1
        answerInstall = { [self] in
            if installError == nil {
                installedVersion = AdrenalineHelperConstants.helperVersion
            }
            completion(installError)
        }
        if !holdsInstall { answerInstall?() }
    }

    func enableLidClosePrevention(completion: @escaping (Error?) -> Void) {
        enableCallCount += 1
        if let enableError {
            completion(enableError)
            return
        }
        enabled = true
        completion(nil)
    }

    func disableLidClosePrevention(completion: @escaping (Error?) -> Void) {
        disableCallCount += 1
        if let disableError {
            completion(disableError)
            return
        }
        enabled = false
        completion(nil)
    }

    func readLidClosePreventionStatus(completion: @escaping (Result<Bool, Error>) -> Void) {
        statusCallCount += 1
        completion(.success(enabled))
    }
}

private struct TestError: Error, LocalizedError {
    let errorDescription: String?
}

final class LidCloseControllerTests: XCTestCase {
    func testEnableInstallsHelperThenEnablesLidClosePrevention() {
        let helper = FakePrivilegedHelperClient()
        let controller = LidCloseController(helperClient: helper)
        var receivedError: Error?

        controller.enable { receivedError = $0 }

        XCTAssertNil(receivedError)
        XCTAssertTrue(helper.installed)
        XCTAssertTrue(helper.enabled)
        XCTAssertEqual(helper.installCallCount, 1)
        XCTAssertEqual(helper.enableCallCount, 1)
    }

    func testEnableDoesNotEnableWhenInstallFails() {
        let helper = FakePrivilegedHelperClient()
        helper.installError = TestError(errorDescription: "install failed")
        let controller = LidCloseController(helperClient: helper)
        var receivedError: Error?

        controller.enable { receivedError = $0 }

        XCTAssertEqual(receivedError?.localizedDescription, "install failed")
        XCTAssertFalse(helper.installed)
        XCTAssertFalse(helper.enabled)
        XCTAssertEqual(helper.installCallCount, 1)
        XCTAssertEqual(helper.enableCallCount, 0)
    }

    func testEnablePropagatesEnableFailureAfterInstall() {
        let helper = FakePrivilegedHelperClient()
        helper.enableError = TestError(errorDescription: "enable failed")
        let controller = LidCloseController(helperClient: helper)
        var receivedError: Error?

        controller.enable { receivedError = $0 }

        XCTAssertEqual(receivedError?.localizedDescription, "enable failed")
        XCTAssertTrue(helper.installed)
        XCTAssertFalse(helper.enabled)
        XCTAssertEqual(helper.installCallCount, 1)
        XCTAssertEqual(helper.enableCallCount, 1)
    }

    private func enableWithOutdatedHelper(_ helper: FakePrivilegedHelperClient) -> LidCloseController {
        helper.installedVersion = AdrenalineHelperConstants.helperVersion - 1
        let controller = LidCloseController(helperClient: helper)
        controller.enable { XCTAssertNil($0) }
        XCTAssertEqual(helper.installCallCount, 0, "asked before the old helper confirmed")
        controller.status { _ in }
        return controller
    }

    func testOutdatedHelperProtectsWhileItsUpdateWaitsForThePassword() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        XCTAssertTrue(helper.enabled)
        XCTAssertEqual(helper.installCallCount, 1)
        XCTAssertEqual(helper.enableCallCount, 1)

        helper.answerInstall?()
        XCTAssertEqual(helper.enableCallCount, 2, "the new helper was not told who it works for")
        withExtendedLifetime(controller) {}
    }

    func testUpdateAnsweredAfterTurningOffDoesNotTurnItBackOn() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        controller.disable { _ in }
        helper.answerInstall?()

        XCTAssertFalse(helper.enabled)
    }

    func testDeclinedUpdateKeepsProtectingAndIsNotAskedAgain() {
        let helper = FakePrivilegedHelperClient()
        helper.installError = TestError(errorDescription: "cancelled")
        let controller = enableWithOutdatedHelper(helper)

        controller.disable { _ in }
        controller.enable { XCTAssertNil($0) }
        controller.status { _ in }

        XCTAssertTrue(helper.enabled)
        XCTAssertEqual(helper.installCallCount, 1)
    }

    func testDisableForwardsToHelper() {
        let helper = FakePrivilegedHelperClient()
        helper.enabled = true
        let controller = LidCloseController(helperClient: helper)
        var receivedError: Error?

        controller.disable { receivedError = $0 }

        XCTAssertNil(receivedError)
        XCTAssertFalse(helper.enabled)
        XCTAssertEqual(helper.disableCallCount, 1)
    }

    func testStatusForwardsToHelper() {
        let helper = FakePrivilegedHelperClient()
        helper.enabled = true
        let controller = LidCloseController(helperClient: helper)
        var receivedResult: Result<Bool, Error>?

        controller.status { receivedResult = $0 }

        guard case .success(let enabled)? = receivedResult else {
            return XCTFail("Expected successful status result")
        }

        XCTAssertTrue(enabled)
        XCTAssertEqual(helper.statusCallCount, 1)
    }
}
