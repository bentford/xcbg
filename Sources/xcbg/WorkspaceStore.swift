import AppKit
import Observation
import XcbgCore

/// The open workspaces, which one is selected, the simulator list, and where xcb is.
@MainActor
@Observable
final class WorkspaceStore {
    private(set) var sessions: [WorkspaceSession] = []
    var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: Keys.selected) }
    }

    private(set) var simulators: [Simulator] = []
    private(set) var isLoadingSimulators = false

    private(set) var xcbPath: String?
    private(set) var xcbVersion: String?
    /// Tools xcb needs that aren't installed, shown as a banner.
    private(set) var missingTools: [String] = []

    var alertMessage: String?

    /// Preferences → "Use .xcbrc": read each project's `.xcbrc`, write choices made in the
    /// window back to it, and let xcb take the simulators from it. Off: flags only.
    var useXcbrc: Bool {
        didSet {
            guard useXcbrc != oldValue else { return }
            UserDefaults.standard.set(useXcbrc, forKey: Keys.useXcbrc)
            for session in sessions {
                session.useXcbrc = useXcbrc
                if useXcbrc { session.loadXcbrc() }
            }
        }
    }

    private enum Keys {
        static let workspaces = "workspaces"
        static let selected = "selectedWorkspace"
        static let useXcbrc = "useXcbrc"
    }

    init() {
        useXcbrc = UserDefaults.standard.object(forKey: Keys.useXcbrc) as? Bool ?? true
        if let data = UserDefaults.standard.data(forKey: Keys.workspaces),
           let configs = try? JSONDecoder().decode([WorkspaceConfig].self, from: data) {
            sessions = configs.map(makeSession)
        }
        let saved = UserDefaults.standard.string(forKey: Keys.selected).flatMap(UUID.init(uuidString:))
        selectedID = sessions.first { $0.id == saved }?.id ?? sessions.first?.id
    }

    var selected: WorkspaceSession? {
        sessions.first { $0.id == selectedID }
    }

    func simulator(id: String?) -> Simulator? {
        simulators.first { $0.id == id }
    }

    // MARK: - Startup

    func start() async {
        checkTools()
        async let versionTask: Void = loadXcbVersion()
        async let simulatorTask: Void = refreshSimulators()
        _ = await (versionTask, simulatorTask)
        reloadXcbrc()
        sessions.forEach(applyDefaultSimulator)
        for session in sessions {
            await session.loadSchemes()
        }
    }

    func checkTools() {
        xcbPath = Tools.locateXcb()
        var missing: [String] = []
        if xcbPath == nil { missing.append("xcb") }
        if Tools.which("xcbeautify") == nil { missing.append("xcbeautify (brew install xcbeautify)") }
        if !FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") { missing.append("Xcode command line tools") }
        missingTools = missing
    }

    private func loadXcbVersion() async {
        guard let xcbPath else { return }
        let result = await Tools.capture(xcbPath, ["--version"])
        xcbVersion = result.status == 0 ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    func refreshSimulators() async {
        guard !isLoadingSimulators else { return }
        isLoadingSimulators = true
        defer { isLoadingSimulators = false }
        let result = await Tools.capture("/usr/bin/xcrun", ["simctl", "list", "devices", "available", "-j"])
        do {
            simulators = try SimulatorList.parse(Data(result.output.utf8))
        } catch {
            alertMessage = "Could not list simulators (simctl exited \(result.status))."
        }
    }

    // MARK: - Workspaces

    /// Opens a .xcworkspace, a .xcodeproj, or a folder containing one.
    func open(_ url: URL) {
        guard let path = Self.workspacePath(for: url) else {
            alertMessage = "No .xcworkspace or .xcodeproj found at \(url.path)."
            return
        }
        if let existing = sessions.first(where: { $0.config.path == path }) {
            selectedID = existing.id
            return
        }
        let session = makeSession(WorkspaceConfig(path: path))
        session.loadXcbrc(onlyMissing: !useXcbrc)
        applyDefaultSimulator(session)
        sessions.append(session)
        selectedID = session.id
        save()
        Task { await session.loadSchemes() }
    }

    func close(_ session: WorkspaceSession) {
        session.stop()
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions.remove(at: index)
        if selectedID == session.id {
            selectedID = sessions.indices.contains(index) ? sessions[index].id : sessions.last?.id
        }
        save()
    }

    /// Moves a workspace into another's position, as when dragging tabs.
    /// Number shortcuts (⌘1–⌘9) follow the new order.
    func move(_ id: UUID, to targetID: UUID) {
        guard id != targetID,
              let from = sessions.firstIndex(where: { $0.id == id }),
              let to = sessions.firstIndex(where: { $0.id == targetID }) else { return }
        sessions.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        save()
    }

    func select(index: Int) {
        guard sessions.indices.contains(index) else { return }
        selectedID = sessions[index].id
    }

    /// Next (+1) or previous (-1) workspace, wrapping around.
    func selectAdjacent(_ offset: Int) {
        guard !sessions.isEmpty else { return }
        let current = sessions.firstIndex { $0.id == selectedID } ?? 0
        let next = (current + offset + sessions.count) % sessions.count
        selectedID = sessions[next].id
    }

    /// Re-reads every workspace's `.xcbrc` (when "Use .xcbrc" is on), e.g. when xcbg
    /// becomes active after `xcb select` was run in a terminal.
    func reloadXcbrc() {
        guard useXcbrc else { return }
        sessions.forEach { $0.loadXcbrc() }
    }

    func terminateAll() {
        sessions.forEach { $0.terminate() }
    }

    // MARK: - Commands on the selected workspace

    func buildSelected() { selected?.start(.build, xcb: xcbPath) }
    func runSelected() { selected?.start(.buildRun, xcb: xcbPath) }
    func testSelected() { selected?.start(.test, xcb: xcbPath) }
    func streamLogsSelected() { selected?.start(.log, xcb: xcbPath) }
    func stopSelected() { selected?.stop() }
    func clearSelectedLog() { selected?.clearLogs() }

    // MARK: - Private

    /// For a workspace with no simulator yet: a booted iPhone, else the newest iPhone.
    private func applyDefaultSimulator(_ session: WorkspaceSession) {
        guard session.config.simulatorID == nil else { return }
        let iPhones = simulators.filter { $0.name.hasPrefix("iPhone") }
        session.config.simulatorID = (iPhones.first(where: \.isBooted) ?? iPhones.first ?? simulators.first)?.id
    }

    private func makeSession(_ config: WorkspaceConfig) -> WorkspaceSession {
        let session = WorkspaceSession(config: config)
        session.useXcbrc = useXcbrc
        session.simulatorInfo = { [weak self] id in self?.simulator(id: id) }
        session.onConfigChange = { [weak self] in self?.save() }
        return session
    }

    private func save() {
        let configs = sessions.map(\.config)
        if let data = try? JSONEncoder().encode(configs) {
            UserDefaults.standard.set(data, forKey: Keys.workspaces)
        }
    }

    static func workspacePath(for url: URL) -> String? {
        let fm = FileManager.default
        switch url.pathExtension {
        case "xcworkspace":
            return url.path
        case "xcodeproj":
            let embedded = url.appendingPathComponent("project.xcworkspace").path
            return fm.fileExists(atPath: embedded) ? embedded : nil
        default:
            guard let entries = try? fm.contentsOfDirectory(atPath: url.path) else { return nil }
            let sorted = entries.sorted()
            if let workspace = sorted.first(where: { $0.hasSuffix(".xcworkspace") }) {
                return url.appendingPathComponent(workspace).path
            }
            if let project = sorted.first(where: { $0.hasSuffix(".xcodeproj") }) {
                return workspacePath(for: url.appendingPathComponent(project))
            }
            return nil
        }
    }
}
