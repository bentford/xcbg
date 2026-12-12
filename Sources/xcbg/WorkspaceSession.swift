import AppKit
import Observation
import XcbgCore

/// What's saved for each open workspace.
struct WorkspaceConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Absolute path of the .xcworkspace (for a bare project, its embedded project.xcworkspace).
    var path: String
    var scheme: String?
    /// The simulator, or with several, the first (primary) one: it's the one built for.
    var simulatorID: String?
    /// Run on every simulator in `simulatorIDs` instead of just `simulatorID`.
    var multipleSimulators = false
    /// The simulators picked in multiple mode, in the order picked; the first is primary.
    var simulatorIDs: [String] = []
    /// Start `xcb log` after a successful `xcb build run`.
    var streamLogsAfterRun = true
    /// Widths of the per-simulator log panes as fractions, once resized; empty = equal.
    var paneFractions: [Double] = []

    init(path: String) {
        self.path = path
    }

    /// Fields added later are optional, so workspaces saved by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        scheme = try c.decodeIfPresent(String.self, forKey: .scheme)
        simulatorID = try c.decodeIfPresent(String.self, forKey: .simulatorID)
        multipleSimulators = try c.decodeIfPresent(Bool.self, forKey: .multipleSimulators) ?? false
        simulatorIDs = try c.decodeIfPresent([String].self, forKey: .simulatorIDs) ?? []
        streamLogsAfterRun = try c.decodeIfPresent(Bool.self, forKey: .streamLogsAfterRun) ?? true
        paneFractions = try c.decodeIfPresent([Double].self, forKey: .paneFractions) ?? []
    }

    /// The simulators a run uses, primary first.
    var targetSimulatorIDs: [String] {
        if multipleSimulators, !simulatorIDs.isEmpty { return simulatorIDs }
        return simulatorID.map { [$0] } ?? []
    }
}

/// One column of the log area: the main log, or in multiple mode one per simulator.
struct LogPane: Identifiable {
    let id: String
    /// Nil for the main log when only one simulator is used.
    let simulatorID: String?
    let buffer: LogBuffer
}

/// An open workspace: its settings, its logs, and the xcb processes running for it.
@MainActor
@Observable
final class WorkspaceSession: Identifiable {
    enum Activity: Equatable {
        case idle, building, launching, testing, streamingLogs, stopping

        var label: String {
            switch self {
            case .idle: "Idle"
            case .building: "Building…"
            case .launching: "Launching…"
            case .testing: "Testing…"
            case .streamingLogs: "Streaming logs"
            case .stopping: "Stopping…"
            }
        }
    }

    var config: WorkspaceConfig {
        didSet { if config != oldValue { onConfigChange?() } }
    }
    private(set) var schemes: [String] = []
    private(set) var isLoadingSchemes = false
    private(set) var activity: Activity = .idle
    /// Summary of the last finished command, e.g. "build run succeeded".
    private(set) var lastResult: (text: String, succeeded: Bool)?

    /// The main log. With several simulators it's the primary simulator's pane, and also
    /// where xcbg's own messages go.
    @ObservationIgnored let log = LogBuffer()
    /// Logs for the other simulators in multiple mode, by simulator ID.
    @ObservationIgnored private var simulatorLogs: [String: LogBuffer] = [:]
    @ObservationIgnored var onConfigChange: (() -> Void)?
    /// Read and write `.xcbrc`, and let xcb take the simulators from it (Preferences).
    @ObservationIgnored var useXcbrc = false
    /// Looks up a simulator's name and OS, for SIMULATOR_NAME/SIMULATOR_OS.
    @ObservationIgnored var simulatorInfo: (String) -> Simulator? = { _ in nil }

    // The run in progress: phases still to start, and processes running now.
    @ObservationIgnored private var jobs: [ChildProcess] = []
    @ObservationIgnored private var remainingPhases: [[RunStep]] = []
    @ObservationIgnored private var runAction: XcbInvocation.Action?
    @ObservationIgnored private var runXcb = ""
    @ObservationIgnored private var runSimulators: [String] = []
    /// Simulators where a step failed; their later steps are skipped.
    @ObservationIgnored private var failedSimulators: Set<String> = []
    @ObservationIgnored private var runFailed = false
    @ObservationIgnored private var stopRequested = false
    /// Stopping a log stream is how a run normally ends, so it doesn't count as a failure.
    @ObservationIgnored private var stoppedWhileStreaming = false
    /// A command to start once the running one has stopped (e.g. ⌘R while building).
    @ObservationIgnored private var queued: (action: XcbInvocation.Action, xcb: String)?

    nonisolated var id: UUID { configID }
    private let configID: UUID

    init(config: WorkspaceConfig) {
        self.config = config
        self.configID = config.id
    }

    var isRunning: Bool { activity != .idle }

    /// "MyApp" for MyApp.xcworkspace, or for MyApp.xcodeproj/project.xcworkspace.
    var name: String {
        let url = URL(fileURLWithPath: config.path)
        if url.lastPathComponent == "project.xcworkspace" {
            return url.deletingLastPathComponent().deletingPathExtension().lastPathComponent
        }
        return url.deletingPathExtension().lastPathComponent
    }

    /// The project folder's name, shown on the workspace's tab.
    var folderName: String {
        URL(fileURLWithPath: directory).lastPathComponent
    }

    /// The folder xcb runs in: the one holding the .xcworkspace or .xcodeproj.
    var directory: String {
        var url = URL(fileURLWithPath: config.path).deletingLastPathComponent()
        if url.pathExtension == "xcodeproj" { url.deleteLastPathComponent() }
        return url.path
    }

    // MARK: - Logs

    /// One pane per simulator in multiple mode (the primary's is the main log); otherwise
    /// just the main log.
    var panes: [LogPane] {
        let targets = config.targetSimulatorIDs
        guard config.multipleSimulators, targets.count > 1 else {
            return [LogPane(id: "main", simulatorID: nil, buffer: log)]
        }
        return targets.map { LogPane(id: $0, simulatorID: $0, buffer: buffer(for: $0)) }
    }

    func clearLogs() {
        log.clear()
        simulatorLogs.values.forEach { $0.clear() }
    }

    /// Where a simulator's output goes: the main log for the primary (or only) simulator,
    /// otherwise that simulator's own pane.
    private func buffer(for simulatorID: String) -> LogBuffer {
        let targets = runSimulators.isEmpty ? config.targetSimulatorIDs : runSimulators
        if simulatorID == targets.first || targets.count < 2 { return log }
        if let existing = simulatorLogs[simulatorID] { return existing }
        let created = LogBuffer()
        simulatorLogs[simulatorID] = created
        return created
    }

    // MARK: - Simulator selection

    func setMultipleSimulators(_ on: Bool) {
        if on {
            if config.simulatorIDs.isEmpty, let id = config.simulatorID { config.simulatorIDs = [id] }
        } else if let primary = config.simulatorIDs.first {
            config.simulatorID = primary
        }
        config.multipleSimulators = on
        writeXcbrc()
    }

    /// Adds or removes a simulator in multiple mode. The first one picked is primary.
    func toggleSimulator(_ id: String) {
        if let index = config.simulatorIDs.firstIndex(of: id) {
            config.simulatorIDs.remove(at: index)
        } else {
            config.simulatorIDs.append(id)
        }
        if let primary = config.simulatorIDs.first { config.simulatorID = primary }
        writeXcbrc()
    }

    // MARK: - Schemes

    func loadSchemes() async {
        guard !isLoadingSchemes else { return }
        isLoadingSchemes = true
        defer { isLoadingSchemes = false }
        let result = await Tools.capture("/usr/bin/xcrun", ["xcodebuild", "-workspace", config.path, "-list", "-json"], directory: directory)
        let found = SchemeList.parse(result.output)
        schemes = found
        if found.isEmpty {
            log.appendNote("Could not list schemes for \(config.path) (xcodebuild exited \(result.status)).", color: .systemRed)
        } else if config.scheme == nil || !found.contains(config.scheme!) {
            config.scheme = found.first { $0 == name } ?? found.first
        }
    }

    // MARK: - .xcbrc

    var xcbrcPath: String { "\(directory)/.xcbrc" }

    /// The workspace as xcb saves it in WORKSPACE: relative to the folder.
    private var workspaceRelativePath: String {
        config.path.hasPrefix(directory + "/") ? String(config.path.dropFirst(directory.count + 1)) : config.path
    }

    /// Takes the scheme and simulators from `.xcbrc`. With "Use .xcbrc" on, this runs when
    /// the workspace opens, when xcbg becomes active and before every run, so a change made
    /// with `xcb select` in a terminal shows up here. With it off, it only fills in what's
    /// missing when a workspace is first opened (`onlyMissing`).
    func loadXcbrc(onlyMissing: Bool = false) {
        guard let text = try? String(contentsOfFile: xcbrcPath, encoding: .utf8) else { return }
        let values = Xcbrc.parse(text)
        var updated = config
        if let scheme = values["SCHEME"], !scheme.isEmpty, !(onlyMissing && updated.scheme != nil) {
            updated.scheme = scheme
        }
        if let primary = values["SIMULATOR_ID"], !primary.isEmpty, !(onlyMissing && updated.simulatorID != nil) {
            updated.simulatorID = primary
            let extras = Xcbrc.idList(values["SIMULATOR_IDS"]).filter { $0 != primary }
            if !extras.isEmpty {
                updated.multipleSimulators = true
                updated.simulatorIDs = [primary] + extras
            } else if updated.multipleSimulators {
                // The file names one simulator; keep multiple mode on, with just that one
                updated.simulatorIDs = [primary]
            }
        }
        config = updated
    }

    /// Writes the scheme and simulators to `.xcbrc`, the way `xcb select` does, if "Use
    /// .xcbrc" is on. Other keys, comments and line order are kept; the file is only
    /// rewritten if something changed.
    func writeXcbrc() {
        guard useXcbrc else { return }
        let existing = (try? String(contentsOfFile: xcbrcPath, encoding: .utf8)) ?? ""
        let saved = Xcbrc.parse(existing)
        var changes: [(key: String, value: String)] = [("WORKSPACE", workspaceRelativePath)]
        if let scheme = config.scheme, !scheme.isEmpty {
            changes.append(("SCHEME", scheme))
        }
        let targets = config.targetSimulatorIDs
        if let primary = targets.first {
            changes.append(("DESTINATION_TYPE", "simulator"))
            changes.append(("SIMULATOR_ID", primary))
            // xcb shows the name and OS for the saved ID. If the simulator list isn't loaded,
            // keep them when the ID is unchanged rather than erasing them.
            if let simulator = simulatorInfo(primary) {
                changes.append(("SIMULATOR_NAME", simulator.name))
                changes.append(("SIMULATOR_OS", simulator.os))
            } else if saved["SIMULATOR_ID"] != primary {
                changes.append(("SIMULATOR_NAME", ""))
                changes.append(("SIMULATOR_OS", ""))
            }
            changes.append(("SIMULATOR_IDS", targets.dropFirst().joined(separator: ",")))
        }
        let updated = Xcbrc.updating(existing, with: changes)
        guard updated != existing else { return }
        do {
            try updated.write(toFile: xcbrcPath, atomically: true, encoding: .utf8)
        } catch {
            log.appendNote("Could not write \(xcbrcPath): \(error.localizedDescription)", color: .systemRed)
        }
    }

    // MARK: - Choices made in the window (written back to .xcbrc)

    func chooseScheme(_ scheme: String) {
        config.scheme = scheme
        writeXcbrc()
    }

    func chooseSimulator(_ id: String) {
        config.simulatorID = id
        writeXcbrc()
    }

    // MARK: - Running xcb

    func start(_ action: XcbInvocation.Action, xcb: String?) {
        guard let xcb else {
            log.appendNote("xcb was not found. Build the app with scripts/bundle.sh, or install xcb to ~/bin.", color: .systemRed)
            return
        }
        guard config.scheme?.isEmpty == false else {
            log.appendNote("Choose a scheme first.", color: .systemOrange)
            return
        }
        let simulators = config.targetSimulatorIDs
        guard !simulators.isEmpty else {
            log.appendNote("Choose a simulator first.", color: .systemOrange)
            return
        }
        if isRunning {
            queued = (action, xcb)
            stop()
            return
        }
        if useXcbrc {
            // Pick up changes made in a terminal, then save anything only chosen here
            // (such as a default scheme), so xcb reads what the window shows
            loadXcbrc()
            writeXcbrc()
        }
        let simulatorsToRun = config.targetSimulatorIDs

        runAction = action
        runXcb = xcb
        runSimulators = simulatorsToRun
        failedSimulators = []
        runFailed = false
        stopRequested = false
        stoppedWhileStreaming = false
        remainingPhases = RunPlan.phases(for: action, simulators: simulatorsToRun,
                                         streamLogsAfterRun: config.streamLogsAfterRun, fromXcbrc: useXcbrc)
        startNextPhase()
    }

    func stop() {
        guard isRunning, !jobs.isEmpty else { return }
        stopRequested = true
        stoppedWhileStreaming = activity == .streamingLogs
        remainingPhases = []
        activity = .stopping
        jobs.forEach { $0.stop() }
    }

    /// Kills every process group without waiting, for app quit.
    func terminate() {
        jobs.forEach { $0.forceKill() }
    }

    private func startNextPhase() {
        guard !stopRequested, !runFailed, !remainingPhases.isEmpty else {
            finishRun()
            return
        }
        let phase = remainingPhases.removeFirst().filter { !failedSimulators.contains($0.simulatorID) }
        guard let first = phase.first else {
            startNextPhase()
            return
        }
        activity = switch first.action {
        case .build, .buildRun: .building
        case .run: .launching
        case .test: .testing
        case .log: .streamingLogs
        }
        for step in phase {
            launch(step)
        }
        if jobs.isEmpty {
            // Every step failed to start
            startNextPhase()
        }
    }

    private func launch(_ step: RunStep) {
        let output = buffer(for: step.simulatorID)
        let invocation = XcbInvocation(workspacePath: config.path, scheme: config.scheme ?? "", simulatorID: step.simulatorID)
        let arguments = invocation.arguments(for: step.action, extra: step.extraArguments, passSimulator: step.passesSimulator)
        let child = ChildProcess()
        output.appendNote("▶ xcb " + arguments.map(Self.quoted).joined(separator: " "), color: .controlAccentColor)
        do {
            try child.start(
                executable: runXcb,
                arguments: arguments,
                directory: directory,
                environment: Tools.environment(),
                onOutput: { data in
                    MainActor.assumeIsolated { output.append(data) }
                },
                onExit: { [weak self] status in
                    MainActor.assumeIsolated { self?.finished(step, child: child, status: status) }
                }
            )
            jobs.append(child)
        } catch {
            output.appendNote(error.localizedDescription, color: .systemRed)
            recordFailure(step)
        }
    }

    private func finished(_ step: RunStep, child: ChildProcess, status: Int32) {
        let output = buffer(for: step.simulatorID)
        output.flush()
        jobs.removeAll { $0 === child }

        let name = step.action.name
        if stopRequested {
            output.appendNote("■ \(name) stopped", color: .secondaryLabelColor)
        } else if status == 0 {
            output.appendNote("✓ \(name) finished", color: .systemGreen)
        } else {
            output.appendNote("✗ \(name) exited with status \(status)", color: .systemRed)
            recordFailure(step)
        }

        if jobs.isEmpty {
            startNextPhase()
        }
    }

    private func recordFailure(_ step: RunStep) {
        failedSimulators.insert(step.simulatorID)
        if RunPlan.failureStopsAll(step.action) { runFailed = true }
    }

    private func finishRun() {
        activity = .idle
        if let action = runAction {
            let name = action.name
            let failures = failedSimulators.count
            if failures > 0 {
                let detail = runSimulators.count > 1 ? " on \(failures) of \(runSimulators.count) simulators" : ""
                lastResult = ("\(name) failed\(detail)", false)
            } else if stopRequested && !stoppedWhileStreaming {
                lastResult = ("\(name) stopped", false)
            } else {
                lastResult = ("\(name) succeeded", true)
            }
        }
        runAction = nil
        runSimulators = []

        if let next = queued {
            queued = nil
            start(next.action, xcb: next.xcb)
        }
    }

    private static func quoted(_ argument: String) -> String {
        argument.contains(where: { $0 == " " || $0 == "\"" || $0 == "'" }) ? "'\(argument)'" : argument
    }
}
