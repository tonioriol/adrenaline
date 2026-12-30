import Foundation

/// Opens the app again after a crash, a kill or a Force Quit, but not after a normal quit, and after an update that ended
/// the app and failed to open it.
///
/// The app starts a watcher, the bundled `adrenaline` tool, and keeps the write end of its input. A quit writes a byte
/// first, an update another one before that; input that ends without any means the app died. No privileged helper is
/// involved.
public final class CrashReopener {
    /// The hidden `adrenaline` command that runs `CrashWatch`.
    public static let command = "reopen-after-crash"
    /// Tells a reopened app how many times in a row that has happened.
    static let countArgument = "--reopened"

    private let tool: URL
    private let app: URL
    private let count: Int
    private var input: FileHandle?

    public init(
        tool: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/adrenaline"),
        app: URL = Bundle.main.bundleURL,
        launchArguments: [String] = CommandLine.arguments
    ) {
        self.tool = tool
        self.app = app
        count = launchArguments.firstIndex(of: Self.countArgument)
            .flatMap { launchArguments.dropFirst($0 + 1).first }
            .flatMap { Int($0) } ?? 0
    }

    public func start() {
        // A bare `swift run` has no bundle and no tool.
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { return }
        let pipe = Pipe()
        // Writing to a watcher that is gone must not kill the app.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // Held open by any other program the app starts, it would hide the app's death.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        // It leads its own process group, so launchd's clean-up after a dead app leaves it alone.
        let watcher = Process()
        watcher.executableURL = tool
        watcher.arguments = [Self.command, app.path, String(count)]
        // Not the pipe itself: the watcher's `Process` would then keep the write end open too.
        watcher.standardInput = pipe.fileHandleForReading
        watcher.standardOutput = FileHandle.nullDevice
        watcher.standardError = FileHandle.nullDevice
        do {
            try watcher.run()
            input = pipe.fileHandleForWriting
        } catch {
            NSLog("Adrenaline: no watcher to reopen it after a crash: \(error.localizedDescription)")
        }
    }

    /// The app is ending on purpose.
    public func quitting() {
        tell("q")
    }

    /// An update is about to end the app and open the new version.
    public func updating() {
        tell("u")
    }

    /// The update is over, and the app still runs.
    public func updateEnded() {
        tell("c")
    }

    private func tell(_ byte: String) {
        guard let input else { return }
        _ = write(input.fileDescriptor, byte, 1)
    }
}

/// The watcher's side.
public struct CrashWatch {
    /// An app that dies at every start is left alone after this many times.
    static let limit = 3
    /// After this long the app was fine, and the count starts over.
    static let settled: TimeInterval = 600

    let input: Int32
    /// Room for whoever ended the app to start it again, a reinstall for one.
    let delay: TimeInterval
    /// Room for an update to replace the app and open it.
    let updateDelay: TimeInterval
    let gaveUp: () -> Void
    let isRunning: (_ app: String) -> Bool
    let open: (_ app: String, _ count: Int) -> Void

    public init(
        input: Int32 = STDIN_FILENO,
        delay: TimeInterval = 5,
        updateDelay: TimeInterval = 60,
        gaveUp: @escaping () -> Void = CrashWatch.notify,
        isRunning: @escaping (_ app: String) -> Bool = CrashWatch.finder(ignoring: getppid()),
        open: @escaping (_ app: String, _ count: Int) -> Void = CrashWatch.openInBackground
    ) {
        self.input = input
        self.delay = delay
        self.updateDelay = updateDelay
        self.gaveUp = gaveUp
        self.isRunning = isRunning
        self.open = open
    }

    /// Returns once the app has quit, or runs again: a new process has a watcher of its own.
    public func run(app: String, count: Int, started: Date = Date()) {
        var updating = false
        var byte: UInt8 = 0
        while true {
            let got = read(input, &byte, 1)
            if got == 0 { break }
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { return }
            switch byte {
            case UInt8(ascii: "u"): updating = true
            case UInt8(ascii: "c"): updating = false
            default: if !updating { return }
            }
        }

        let count = updating || Date().timeIntervalSince(started) >= Self.settled ? 0 : count
        guard count < Self.limit else { return gaveUp() }
        let room = updating ? updateDelay : delay
        // `open` can fail while macOS still counts the old process as running, and reports success for an app that dies
        // at once.
        for _ in 0 ..< 3 {
            if runs(app, within: room) { return }
            open(app, count + 1)
            // An app that dies at once is still listed for a moment.
            Thread.sleep(forTimeInterval: min(3, delay))
        }
        if !runs(app, within: room) { gaveUp() }
    }

    private func runs(_ app: String, within room: TimeInterval) -> Bool {
        let end = Date(timeIntervalSinceNow: room)
        while !isRunning(app) {
            let left = end.timeIntervalSinceNow
            guard left > 0 else { return false }
            Thread.sleep(forTimeInterval: min(left, 1))
        }
        return true
    }

    /// Finds a process of the app at a path, except the one that just ended, which macOS may still list.
    public static func finder(ignoring old: pid_t) -> (_ app: String) -> Bool {
        { app in
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            // macOS reports paths without symbolic links.
            let folder = (realpath(app, &buffer) == nil ? app : String(cString: buffer)) + "/Contents/MacOS/"
            var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
            let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
            return pids.prefix(Int(max(found, 0))).contains { pid in
                pid != old && proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
                    && String(cString: buffer).hasPrefix(folder)
            }
        }
    }

    /// The app is gone, so the tool speaks for it.
    public static func notify() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "display notification \"It keeps closing by itself, so nothing keeps your Mac awake now. Open it to try again.\" with title \"Adrenaline stays closed\""
        ]
        try? process.run()
        process.waitUntilExit()
    }

    /// Does nothing to an app that already runs again.
    public static func openInBackground(app: String, count: Int) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", app, "--args", CrashReopener.countArgument, String(count)]
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}
