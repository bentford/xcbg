import Foundation

/// Finds xcb and the tools it needs, and builds the environment it runs in.
public enum Tools {
    /// GUI apps start with a minimal PATH (/usr/bin:/bin:/usr/sbin:/sbin), which misses
    /// ~/bin (where xcb installs) and Homebrew (xcbeautify). Put those first.
    public static func environment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        let home = base["HOME"] ?? NSHomeDirectory()
        let extra = ["\(home)/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let existing = (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        env["PATH"] = (extra + existing.filter { !extra.contains($0) }).joined(separator: ":")
        // Keep xcb's interactive picker off: it needs a TTY and TERM, and we have neither.
        env["TERM"] = "dumb"
        env.removeValue(forKey: "TERM_PROGRAM")
        return env
    }

    /// Where xcb comes from, in order: the copy bundled in xcbg.app, one next to the
    /// executable (`swift run` after scripts/bundle.sh), `XCBG_XCB` if set, then PATH.
    public static func locateXcb(bundle: Bundle = .main, environment env: [String: String] = environment()) -> String? {
        var candidates: [String] = []
        if let override = env["XCBG_XCB"], !override.isEmpty { candidates.append(override) }
        candidates.append(bundle.bundleURL.appendingPathComponent("Contents/Helpers/xcb").path)
        if let executable = bundle.executableURL {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent("xcb").path)
        }
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return found
        }
        return which("xcb", environment: env)
    }

    /// Equivalent of `command -v name` on the given environment's PATH.
    public static func which(_ name: String, environment env: [String: String] = environment()) -> String? {
        for dir in (env["PATH"] ?? "").split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Runs a command to completion and returns its stdout (stderr discarded).
    /// For short metadata commands only: simctl list, xcodebuild -list, xcb --version.
    public static func capture(_ executable: String, _ arguments: [String], directory: String? = nil) async -> (status: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = environment()
                if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (127, ""))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

/// xcb command lines. The workspace and scheme are always passed as flags. The
/// simulator is too, unless the step leaves it to `.xcbrc` (SIMULATOR_ID/SIMULATOR_IDS).
public struct XcbInvocation: Equatable, Sendable {
    public enum Action: Sendable {
        /// `xcb build`, `xcb build run`, `xcb run` (launch the last build), `xcb test`, `xcb log`
        case build, buildRun, run, test, log

        public var name: String {
            switch self {
            case .build: "build"
            case .buildRun: "build run"
            case .run: "run"
            case .test: "test"
            case .log: "log"
            }
        }
    }

    public var workspacePath: String
    public var scheme: String
    public var simulatorID: String

    public init(workspacePath: String, scheme: String, simulatorID: String) {
        self.workspacePath = workspacePath
        self.scheme = scheme
        self.simulatorID = simulatorID
    }

    /// `passSimulator: false` leaves out `--simulator-id`, so xcb uses `.xcbrc`'s
    /// simulators, several if SIMULATOR_IDS is set.
    public func arguments(for action: Action, extra: [String] = [], passSimulator: Bool = true) -> [String] {
        let verb: [String] = switch action {
        case .build: ["build"]
        case .buildRun: ["build", "run"]
        case .run: ["run"]
        case .test: ["test"]
        case .log: ["log"]
        }
        // --simulator-id also clears any SIMULATOR_IDS from .xcbrc, so exactly one simulator is used
        let simulator = passSimulator ? ["--simulator-id", simulatorID] : []
        return verb + ["-w", workspacePath, "-s", scheme, "-d", "simulator"] + simulator + extra
    }
}

/// One xcb command for one simulator.
public struct RunStep: Equatable, Sendable {
    public let action: XcbInvocation.Action
    /// The simulator the step is for, whose log pane gets its output.
    public let simulatorID: String
    public let extraArguments: [String]
    /// False when xcb picks the simulators from `.xcbrc` itself.
    public let passesSimulator: Bool

    public init(_ action: XcbInvocation.Action, _ simulatorID: String, extraArguments: [String] = [], passesSimulator: Bool = true) {
        self.action = action
        self.simulatorID = simulatorID
        self.extraArguments = extraArguments
        self.passesSimulator = passesSimulator
    }
}

/// How xcbg runs a command on one or several simulators.
///
/// Phases run one after another; the steps of a phase run in parallel.
///
/// - With `.xcbrc` (`fromXcbrc`), xcb reads the simulators from the file and handles
///   several itself (build once, install on each). xcbg only adds one `xcb log` per
///   simulator, since `xcb log` streams from one.
/// - Flags only: xcb takes several simulators only from `.xcbrc`, so xcbg orchestrates
///   single-simulator commands: `build run` on the first, then `xcb run` on the others.
public enum RunPlan {
    /// Builds assets for every device, so one build works on all the simulators.
    /// xcb passes the same when it has several destinations itself.
    static let allResources = "--no-only-active-resources"

    public static func phases(for action: XcbInvocation.Action, simulators: [String], streamLogsAfterRun: Bool, fromXcbrc: Bool = false) -> [[RunStep]] {
        guard let primary = simulators.first else { return [] }
        if fromXcbrc {
            let logs = simulators.map { RunStep(.log, $0) }
            switch action {
            case .log:
                return [logs]
            case .buildRun:
                return [[RunStep(.buildRun, primary, passesSimulator: false)]] + (streamLogsAfterRun ? [logs] : [])
            case .build, .run, .test:
                return [[RunStep(action, primary, passesSimulator: false)]]
            }
        }
        let others = Array(simulators.dropFirst())
        let shared = others.isEmpty ? [] : [allResources]
        switch action {
        case .build:
            return [[RunStep(.build, primary, extraArguments: shared)]]
        case .test:
            return [[RunStep(.test, primary)]]
        case .run:
            return [simulators.map { RunStep(.run, $0) }]
        case .log:
            return [simulators.map { RunStep(.log, $0) }]
        case .buildRun:
            var phases = [[RunStep(.buildRun, primary, extraArguments: shared)]]
            if !others.isEmpty { phases.append(others.map { RunStep(.run, $0) }) }
            if streamLogsAfterRun { phases.append(simulators.map { RunStep(.log, $0) }) }
            return phases
        }
    }

    /// Whether a failed step stops every later phase (a failed build leaves nothing to
    /// launch), rather than only that simulator's later steps.
    public static func failureStopsAll(_ action: XcbInvocation.Action) -> Bool {
        switch action {
        case .build, .buildRun, .test: true
        case .run, .log: false
        }
    }
}
