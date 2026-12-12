import AppKit
import SwiftUI
import XcbgCore

struct ContentView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            if !store.missingTools.isEmpty {
                MissingToolsBanner(tools: store.missingTools)
            }
            WorkspaceTabBar()
            Divider()
            if let session = store.selected {
                LogArea(session: session)
                Divider()
                StatusBar(session: session)
            } else {
                EmptyStateView()
            }
        }
        .toolbar {
            if let session = store.selected {
                WorkspaceToolbar(session: session)
            }
        }
        .navigationTitle(store.selected?.name ?? "xcbg")
        .navigationSubtitle(store.selected?.activity.label ?? "")
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach(store.open)
            return !urls.isEmpty
        }
        .alert("xcbg", isPresented: Binding(
            get: { store.alertMessage != nil },
            set: { if !$0 { store.alertMessage = nil } }
        )) {
            Button("OK") { store.alertMessage = nil }
        } message: {
            Text(store.alertMessage ?? "")
        }
    }
}

// MARK: - Toolbar

struct WorkspaceToolbar: ToolbarContent {
    @Environment(WorkspaceStore.self) private var store
    @Bindable var session: WorkspaceSession

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { store.runSelected() } label: {
                Label("Run", systemImage: "play.fill")
            }
            .help("Build and run (⌘R)")

            Button { store.stopSelected() } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .help("Stop (⌘.)")
            .disabled(!session.isRunning)

            Button { store.buildSelected() } label: {
                Label("Build", systemImage: "hammer")
            }
            .help("Build (⌘B)")

            Button { store.testSelected() } label: {
                Label("Test", systemImage: "checkmark.diamond")
            }
            .help("Test (⌘U)")
        }

        ToolbarItemGroup(placement: .principal) {
            SchemeButton(session: session)
            SimulatorButton(session: session)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $session.config.streamLogsAfterRun) {
                Label("Logs After Run", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .help("Stream the app's logs (xcb log) after a successful run")

            Button { store.clearSelectedLog() } label: {
                Label("Clear", systemImage: "trash")
            }
            .help("Clear log (⌘K)")
        }
    }
}

struct SchemeButton: View {
    @Bindable var session: WorkspaceSession
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            PickerLabel(systemImage: "square.stack.3d.up", text: session.config.scheme ?? "Choose Scheme")
        }
        .help("Scheme")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            SearchablePicker(
                items: session.schemes.map { .init(id: $0, label: $0) },
                selectedIDs: session.config.scheme.map { [$0] } ?? [],
                prompt: "Search schemes",
                isLoading: session.isLoadingSchemes,
                onRefresh: { Task { await session.loadSchemes() } },
                onChoose: { scheme in
                    session.chooseScheme(scheme)
                    showing = false
                }
            )
        }
    }
}

struct SimulatorButton: View {
    @Environment(WorkspaceStore.self) private var store
    @Bindable var session: WorkspaceSession
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            PickerLabel(systemImage: session.config.multipleSimulators ? "iphone.gen3.badge.plus" : "iphone", text: title)
        }
        .help("Simulator")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            let simulators = store.simulators
            let labels = SimulatorList.labels(simulators)
            let multiple = session.config.multipleSimulators
            VStack(spacing: 0) {
                HStack {
                    Toggle("Multiple simulators", isOn: Binding(
                        get: { session.config.multipleSimulators },
                        set: { session.setMultipleSimulators($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Spacer()
                    if multiple {
                        Text("Builds for the first, then installs on the rest")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)

                SearchablePicker(
                    items: simulators.indices.map { i in
                        .init(id: simulators[i].id, label: labels[i], badge: simulators[i].isBooted ? "Booted" : nil)
                    },
                    selectedIDs: multiple ? session.config.simulatorIDs : session.config.simulatorID.map { [$0] } ?? [],
                    multiple: multiple,
                    prompt: "Search: 17 pro, ipad, 26.2",
                    isLoading: store.isLoadingSimulators,
                    onRefresh: { Task { await store.refreshSimulators() } },
                    onChoose: { id in
                        if session.config.multipleSimulators {
                            session.toggleSimulator(id)
                        } else {
                            session.chooseSimulator(id)
                            showing = false
                        }
                    }
                )
            }
        }
    }

    /// "iPhone 17 (iOS 26.2)", or with several, "iPhone 17 (iOS 26.2) + 2 more".
    private var title: String {
        let ids = session.config.targetSimulatorIDs
        guard let primary = ids.first else { return "Choose Simulator" }
        let name = store.simulator(id: primary)?.label ?? "Unknown Simulator"
        return ids.count > 1 ? "\(name) + \(ids.count - 1) more" : name
    }
}

/// The log: one pane, or with several simulators, one column per simulator.
struct LogArea: View {
    @Environment(WorkspaceStore.self) private var store
    let session: WorkspaceSession

    var body: some View {
        let panes = session.panes
        if panes.count == 1, let pane = panes.first {
            LogPaneView(buffer: pane.buffer)
        } else {
            ProportionalSplitView(
                count: panes.count,
                savedFractions: session.config.paneFractions,
                onResize: { session.config.paneFractions = $0 }
            ) { index in
                let pane = panes[index]
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                        Text(pane.simulatorID.flatMap { store.simulator(id: $0)?.label } ?? "Unknown Simulator")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if index == 0 {
                            Text("Primary")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(.bar)
                    Divider()
                    LogPaneView(buffer: pane.buffer)
                }
            }
        }
    }
}

struct PickerLabel: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
            Text(text)
                .lineLimit(1)
                .frame(maxWidth: 260)
            Image(systemName: "chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Tabs

struct WorkspaceTabBar: View {
    @Environment(WorkspaceStore.self) private var store
    /// The tab being dragged, so the others can move out of its way as it passes.
    @State private var draggingID: UUID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.sessions) { session in
                    WorkspaceTab(session: session, isSelected: session.id == store.selectedID)
                        .opacity(draggingID == session.id ? 0.4 : 1)
                        .onDrag {
                            draggingID = session.id
                            clearDragWhenMouseReleased()
                            return NSItemProvider(object: session.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: TabDropDelegate(target: session.id, store: store, draggingID: $draggingID))
                }
                Button { presentOpenPanel(store: store) } label: {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Open Workspace (⌘O)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(HorizontalWheelScrolling())
        }
        // A horizontal ScrollView still takes whatever height it is offered, which let
        // the bar grow and rubber-band vertically. Hug the tabs' height and only bounce
        // when the tabs actually overflow sideways.
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize)
        .background(.bar)
        // Dropping on the bar's empty space ends the drag too
        .onDrop(of: [.text], isTargeted: nil) { _ in
            let wasDragging = draggingID != nil
            draggingID = nil
            return wasDragging
        }
    }

    /// A drag that ends outside the tab bar (or is cancelled with Esc) gets no drop
    /// callback, so watch for the mouse button coming up and end the drag then.
    private func clearDragWhenMouseReleased() {
        Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            draggingID = nil
        }
    }
}

/// Makes the tab bar's scroll view scroll only sideways: a mouse wheel (or a vertical
/// trackpad swipe) over the bar scrolls the tabs left and right instead of up and down.
/// SwiftUI's ScrollView offers no control over this on macOS 14, so this reaches the
/// NSScrollView behind it from a view placed inside its content.
private struct HorizontalWheelScrolling: NSViewRepresentable {
    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ nsView: WheelView, context: Context) {}
    static func dismantleNSView(_ nsView: WheelView, coordinator: ()) { nsView.stopMonitoring() }

    final class WheelView: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            enclosingScrollView?.verticalScrollElasticity = .none
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.scrollSideways(event) ? nil : event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Scrolls the bar horizontally by a mostly-vertical wheel event over it.
        /// Returns whether the event was used up.
        private func scrollSideways(_ event: NSEvent) -> Bool {
            guard event.window === window, let scrollView = enclosingScrollView,
                  scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil)),
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            else { return false }
            let clipView = scrollView.contentView
            // Line-based wheels report a few units per notch; trackpads report points.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
            let maxX = max(0, (scrollView.documentView?.frame.width ?? 0) - clipView.bounds.width)
            var origin = clipView.bounds.origin
            origin.x = min(max(origin.x - delta, 0), maxX)
            clipView.scroll(to: origin)
            scrollView.reflectScrolledClipView(clipView)
            return true
        }
    }
}

/// Reorders tabs live: as a dragged tab passes over another, the two swap places.
struct TabDropDelegate: DropDelegate {
    let target: UUID
    let store: WorkspaceStore
    @Binding var draggingID: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil
    }

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != target else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            store.move(draggingID, to: target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

struct WorkspaceTab: View {
    @Environment(WorkspaceStore.self) private var store
    let session: WorkspaceSession
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(session.folderName)
                .lineLimit(1)
            Button { store.close(session) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.borderless)
            .opacity(hovering || isSelected ? 1 : 0)
            .help("Close Workspace")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : hovering ? Color.primary.opacity(0.06) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { store.selectedID = session.id }
        .onHover { hovering = $0 }
        .help(session.config.path)
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.config.path)])
            }
            Button("Open in Xcode") {
                NSWorkspace.shared.open(URL(fileURLWithPath: session.config.path))
            }
            Divider()
            Button("Close Workspace") { store.close(session) }
        }
    }

    private var statusColor: Color {
        switch session.activity {
        case .building, .launching, .testing: .orange
        case .streamingLogs: .blue
        case .stopping: .gray
        case .idle:
            switch session.lastResult?.succeeded {
            case true?: .green
            case false?: .red
            case nil: .secondary.opacity(0.4)
            }
        }
    }
}

// MARK: - Status bar, banner, empty state

struct StatusBar: View {
    @Environment(WorkspaceStore.self) private var store
    let session: WorkspaceSession

    var body: some View {
        HStack(spacing: 8) {
            if session.isRunning {
                ProgressView().controlSize(.mini)
                Text(session.activity.label)
            } else if let result = session.lastResult {
                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(result.succeeded ? .green : .red)
                Text(result.text)
            } else {
                Text("Ready")
            }
            Spacer()
            Text(session.directory)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(.tertiary)
            Text(store.useXcbrc ? ".xcbrc" : "flags only")
                .help(store.useXcbrc ? "Settings are read from and saved to .xcbrc (Preferences)" : "Settings are passed as flags; .xcbrc is not written (Preferences)")
            Text(store.xcbVersion ?? (store.xcbPath == nil ? "xcb not found" : "xcb"))
                .help(store.xcbPath ?? "xcb not found")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }
}

struct MissingToolsBanner: View {
    let tools: [String]

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Missing: \(tools.joined(separator: ", "))")
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }
}

struct EmptyStateView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "hammer")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No workspace open")
                .font(.title3)
            Text("Open a .xcworkspace or .xcodeproj, or drop a project folder here.")
                .foregroundStyle(.secondary)
            Button("Open Workspace…") { presentOpenPanel(store: store) }
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
