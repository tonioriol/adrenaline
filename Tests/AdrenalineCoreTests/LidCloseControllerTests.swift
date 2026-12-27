import XCTest
@testable import AdrenalineCore

private final class FakePrivilegedHelperClient: PrivilegedHelperClientProtocol {
    var installedVersion: Int?
    var installed: Bool { installedVersion == AdrenalineHelperConstants.helperVersion }
    /// Set to leave the password prompt unanswered; call it to answer.
    var holdsInstall = false
    var answerInstall: (() -> Void)?
    /// While the old helper is gone and the new one not yet there.
    var isUnreachable = false
    var enableFailuresLeft = 0
    private let unreachable = TestError(errorDescription: "unreachable")
    var enabled = false
    var installCallCount = 0
    var enableCallCount = 0
    var disableCallCount = 0
    var statusCallCount = 0
    var installError: Error?
    var enableError: Error?
    var disableError: Error?

    func helperVersion(completion: @escaping (Result<Int, Error>) -> Void) {
        if isUnreachable { return completion(.failure(unreachable)) }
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
        if isUnreachable { return completion(unreachable) }
        if enableFailuresLeft > 0 {
            enableFailuresLeft -= 1
            return completion(unreachable)
        }
        if let enableError {
            completion(enableError)
            return
        }
        enabled = true
        completion(nil)
    }

    func disableLidClosePrevention(completion: @escaping (Error?) -> Void) {
        disableCallCount += 1
        if isUnreachable { return completion(unreachable) }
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
        let controller = LidCloseController(helperClient: helper, retryDelay: 0.05)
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

    func testNewHelperIsToldAgainWhenTheFirstCallToItFails() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        helper.enableFailuresLeft = 1
        helper.answerInstall?()

        XCTAssertEqual(helper.enableCallCount, 2, "tried again without waiting")
        waitForRetry()
        XCTAssertEqual(helper.enableCallCount, 3)
        withExtendedLifetime(controller) {}
    }

    func testTurningOffBeforeTheNewHelperIsToldAgainStaysOff() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        helper.enableFailuresLeft = 1
        helper.answerInstall?()
        controller.disable { _ in }
        waitForRetry()

        XCTAssertFalse(helper.enabled)
    }

    private func waitForRetry() {
        let waited = expectation(description: "retry delay passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
    }

    func testUpdateAnsweredAfterTurningOffDoesNotTurnItBackOn() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        controller.disable { _ in }
        helper.answerInstall?()

        XCTAssertFalse(helper.enabled)
    }

    func testTurningOffWhileTheHelperIsReplacedIsAppliedByTheNewOne() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)

        helper.isUnreachable = true
        controller.disable { _ in }
        helper.isUnreachable = false
        helper.answerInstall?()

        XCTAssertFalse(helper.enabled)
    }

    func testTurningOnWhileTheHelperIsReplacedWaitsForTheNewOne() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)
        controller.disable { _ in }
        var results: [Error?] = []

        helper.isUnreachable = true
        controller.enable { results.append($0) }
        XCTAssertEqual(results.count, 0)
        XCTAssertEqual(helper.installCallCount, 1, "asked for the password twice")
        helper.isUnreachable = false
        helper.answerInstall?()

        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first ?? nil)
        XCTAssertTrue(helper.enabled)
    }

    func testTurnOnThatFailedWhileTheHelperIsReplacedStaysOff() {
        let helper = FakePrivilegedHelperClient()
        helper.holdsInstall = true
        let controller = enableWithOutdatedHelper(helper)
        controller.disable { _ in }

        helper.enableError = TestError(errorDescription: "interrupted")
        controller.enable { XCTAssertNotNil($0) }
        helper.enableError = nil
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
