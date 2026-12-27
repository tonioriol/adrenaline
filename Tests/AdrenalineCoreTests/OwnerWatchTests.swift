import XCTest
import AdrenalineHelperSupport

final class OwnerWatchTests: XCTestCase {
    private var processes: [Process] = []

    override func tearDown() {
        processes.filter(\.isRunning).forEach { kill($0.processIdentifier, SIGKILL) }
        super.tearDown()
    }

    private func startOwner() throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        try process.run()
        processes.append(process)
        return process
    }

    func testKilledOwnerIsReportedOnlyAfterTheGrace() throws {
        let abandoned = expectation(description: "abandoned")
        let watch = OwnerWatch(grace: 0.5) { abandoned.fulfill() }
        let owner = try startOwner()
        watch.addOwner(owner.processIdentifier)

        let killed = Date()
        kill(owner.processIdentifier, SIGKILL)

        wait(for: [abandoned], timeout: 5)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(killed), 0.5)
    }

    func testOwnerThatEndedBeforeBeingAddedIsReported() throws {
        let abandoned = expectation(description: "abandoned")
        let watch = OwnerWatch(grace: 0.1) { abandoned.fulfill() }
        let owner = try startOwner()
        kill(owner.processIdentifier, SIGKILL)
        owner.waitUntilExit()

        watch.addOwner(owner.processIdentifier)

        wait(for: [abandoned], timeout: 5)
    }

    func testAwaitedOwnerThatNeverComesIsReported() {
        let abandoned = expectation(description: "abandoned")
        let watch = OwnerWatch(grace: 0.1) { abandoned.fulfill() }

        watch.awaitOwner()

        wait(for: [abandoned], timeout: 5)
    }

    func testReopenedAppWithinTheGraceKeepsPrevention() throws {
        let abandoned = expectation(description: "abandoned")
        abandoned.isInverted = true
        let watch = OwnerWatch(grace: 1) { abandoned.fulfill() }
        let first = try startOwner()
        watch.addOwner(first.processIdentifier)
        kill(first.processIdentifier, SIGKILL)
        first.waitUntilExit()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        watch.addOwner(try startOwner().processIdentifier)

        wait(for: [abandoned], timeout: 2)
    }

    func testAnotherLivingOwnerKeepsPrevention() throws {
        let abandoned = expectation(description: "abandoned")
        abandoned.isInverted = true
        let watch = OwnerWatch(grace: 0.1) { abandoned.fulfill() }
        let first = try startOwner()
        watch.addOwner(first.processIdentifier)
        watch.addOwner(try startOwner().processIdentifier)

        kill(first.processIdentifier, SIGKILL)

        wait(for: [abandoned], timeout: 1)
    }

    func testTurningOffDuringTheGraceReportsNothing() throws {
        let abandoned = expectation(description: "abandoned")
        abandoned.isInverted = true
        let watch = OwnerWatch(grace: 1) { abandoned.fulfill() }
        let owner = try startOwner()
        watch.addOwner(owner.processIdentifier)
        kill(owner.processIdentifier, SIGKILL)
        owner.waitUntilExit()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        watch.removeAllOwners()

        wait(for: [abandoned], timeout: 2)
    }
}
