@testable import AdrenalineCore
import XCTest

final class CrashReopenerTests: XCTestCase {
    private var directory: URL!
    private var gaveUp = 0

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("reopener-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The counts `open` was asked for after the app's end of the pipe closed, preceded by `bytes`. The app runs after
    /// `failing` tries, or by itself, and dies `diesAfter` seconds later.
    private func opened(
        sending bytes: String = "", count: Int = 0, upFor: TimeInterval = 1, failing: Int = 0,
        delay: TimeInterval = 0, updateDelay: TimeInterval = 0, runsByItself: Bool = false,
        diesAfter: TimeInterval = .infinity
    ) -> [Int] {
        let pipe = Pipe()
        pipe.fileHandleForWriting.write(Data(bytes.utf8))
        pipe.fileHandleForWriting.closeFile()
        var counts: [Int] = []
        var lastOpen = Date()
        gaveUp = 0
        let watch = CrashWatch(
            input: pipe.fileHandleForReading.fileDescriptor, delay: delay, updateDelay: updateDelay,
            gaveUp: { self.gaveUp += 1 },
            isRunning: { _ in
                runsByItself || counts.count > failing && Date().timeIntervalSince(lastOpen) < diesAfter
            }
        ) { app, count in
            XCTAssertEqual(app, "/A.app")
            counts.append(count)
            lastOpen = Date()
        }
        watch.run(app: "/A.app", count: count, started: Date(timeIntervalSinceNow: -upFor))
        return counts
    }

    func testOpensTheAppAfterACrashButNotAfterAQuit() {
        XCTAssertEqual(opened(), [1])
        XCTAssertEqual(opened(sending: "q"), [])
        XCTAssertEqual(gaveUp, 0)
    }

    func testOpensTheAppAfterAnUpdateThatDidNot() {
        let start = Date()
        // Sparkle ends the app with a normal quit; however often it was reopened before, this is no crash.
        XCTAssertEqual(opened(sending: "uq", count: 3, updateDelay: 0.5), [1])
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.5)
    }

    func testLeavesAnUpdatedAppAloneOnceItRuns() {
        XCTAssertEqual(opened(sending: "uq", updateDelay: 60, runsByItself: true), [])
        XCTAssertEqual(gaveUp, 0)
    }

    func testAnUpdateThatEndedWithoutARelaunchChangesNothing() {
        XCTAssertEqual(opened(sending: "ucq"), [])
        XCTAssertEqual(opened(sending: "uc", count: 1), [2])
    }

    func testFindsTheAppByItsPathButNotTheProcessThatEnded() throws {
        let app = directory.appendingPathComponent("A.app")
        let binary = app.appendingPathComponent("Contents/MacOS/A")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
        // macOS kills a copy that still has Apple's signature.
        try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", binary.path])
            .waitUntilExit()
        XCTAssertFalse(CrashWatch.finder(ignoring: 0)(app.path))
        let process = Process()
        process.executableURL = binary
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        XCTAssertTrue(CrashWatch.finder(ignoring: 0)(app.path))
        XCTAssertFalse(CrashWatch.finder(ignoring: process.processIdentifier)(app.path))
    }

    func testTriesAgainWhenTheAppDoesNotStart() {
        XCTAssertEqual(opened(failing: 1), [1, 1])
        XCTAssertEqual(gaveUp, 0)
        XCTAssertEqual(opened(failing: 9), [1, 1, 1])
        XCTAssertEqual(gaveUp, 1)
    }

    func testTriesAgainWhenTheAppDiesRightAfterItsStart() {
        XCTAssertEqual(opened(delay: 0.3, diesAfter: 0.1), [1, 1, 1])
        XCTAssertEqual(gaveUp, 1)
    }

    func testGivesUpOnAnAppThatDiesAtEveryStart() {
        XCTAssertEqual(opened(count: 2), [3])
        XCTAssertEqual(opened(count: 3), [])
        XCTAssertEqual(gaveUp, 1)
        XCTAssertEqual(opened(count: 3, upFor: 601), [1])
    }

    /// Runs a stand-in watcher that records its arguments, then the bytes it got once its input ends.
    private func record(launchArguments: [String], _ end: (CrashReopener) -> Void) throws -> String {
        let tool = directory.appendingPathComponent("tool")
        let result = directory.appendingPathComponent("result")
        try "#!/bin/sh\nbytes=$(cat)\necho \"$* [$bytes]\" >\"\(result.path).part\"; mv \"\(result.path).part\" \"\(result.path)\"\n"
            .write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        var reopener: CrashReopener? = CrashReopener(
            tool: tool, app: URL(fileURLWithPath: "/A.app"), launchArguments: launchArguments
        )
        reopener?.start()
        end(reopener!)
        reopener = nil
        let done = expectation(for: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: result.path)
        }, evaluatedWith: nil)
        wait(for: [done], timeout: 10)
        return try String(contentsOf: result, encoding: .utf8)
    }

    func testTheWatcherLearnsWhetherTheAppQuit() throws {
        XCTAssertEqual(try record(launchArguments: ["Adrenaline"]) { _ in }, "reopen-after-crash /A.app 0 []\n")
    }

    func testAQuitReachesTheWatcherAndTheCountIsPassedOn() throws {
        XCTAssertEqual(
            try record(launchArguments: ["Adrenaline", "--reopened", "2"]) {
                $0.updating(); $0.updateEnded(); $0.quitting()
            },
            "reopen-after-crash /A.app 2 [ucq]\n"
        )
    }
}
