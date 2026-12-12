import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct XcbgApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("xcbg", id: "main") {
            ContentView()
                .environment(appDelegate.store)
                .frame(minWidth: 760, minHeight: 420)
                .task { await appDelegate.store.start() }
        }
        .defaultSize(width: 1000, height: 680)
        .commands {
            TextEditingCommands()
            XcbgCommands(store: appDelegate.store)
        }

        Settings {
            PreferencesView()
                .environment(appDelegate.store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = WorkspaceStore()
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare executable (`swift run`) rather than from xcbg.app
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handleWorkspaceKey(event) else { return event }
            return nil
        }
    }

    /// `open -a xcbg path/to/project`, or dropping a folder on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(store.open)
    }

    /// Coming back from a terminal: pick up `xcb select` changes to `.xcbrc`.
    func applicationDidBecomeActive(_ notification: Notification) {
        store.reloadXcbrc()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.terminateAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// ⌃1–⌃9 pick a workspace, and ⌘⇧] / ⌘⇧[ move right and left. These are handled
    /// here rather than only as menu shortcuts: menus can't show two shortcuts for one
    /// item, and ⌘⇧] reaches menus as "}", which depends on the keyboard layout.
    /// (⌘1–⌘9 are plain menu shortcuts in the Workspace menu.)
    private func handleWorkspaceKey(_ event: NSEvent) -> Bool {
        guard NSApp.modalWindow == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags == [.command, .shift] {
            switch event.keyCode {
            case 30: store.selectAdjacent(1); return true   // ]
            case 33: store.selectAdjacent(-1); return true  // [
            default: return false
            }
        }
        if flags == [.control], let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
            store.select(index: digit - 1)
            return true
        }
        return false
    }
}

struct XcbgCommands: Commands {
    let store: WorkspaceStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Workspace…") { presentOpenPanel(store: store) }
                .keyboardShortcut("o")
        }
        CommandMenu("Product") {
            Button("Build") { store.buildSelected() }
                .keyboardShortcut("b")
            Button("Run") { store.runSelected() }
                .keyboardShortcut("r")
            Button("Test") { store.testSelected() }
                .keyboardShortcut("u")
            Button("Stream Logs") { store.streamLogsSelected() }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Stop") { store.stopSelected() }
                .keyboardShortcut(".")
            Divider()
            Button("Clear Log") { store.clearSelectedLog() }
                .keyboardShortcut("k")
            Button("Refresh Simulators") { Task { await store.refreshSimulators() } }
        }
        CommandMenu("Workspace") {
            Button("Next Workspace") { store.selectAdjacent(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Workspace") { store.selectAdjacent(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button("Workspace \(number)") { store.select(index: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
            }
            Divider()
            Button("Close Workspace") {
                if let selected = store.selected { store.close(selected) }
            }
        }
        CommandGroup(replacing: .help) {
            Button("xcbg Help") { presentHelpAlert() }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

/// Stands in for the system "Help isn't available" alert, with a link to the repo.
@MainActor
func presentHelpAlert() {
    let repo = "https://github.com/bentford/xcbg"
    let alert = NSAlert()
    alert.messageText = "xcbg Help"
    alert.informativeText = "Documentation and source code are on GitHub:"

    let link = NSTextField(labelWithAttributedString: NSAttributedString(
        string: repo,
        attributes: [.link: URL(string: repo)!, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
    ))
    link.isSelectable = true
    link.allowsEditingTextAttributes = true  // makes the link clickable
    link.sizeToFit()
    alert.accessoryView = link

    alert.addButton(withTitle: "OK")
    alert.runModal()
}

@MainActor
func presentOpenPanel(store: WorkspaceStore) {
    let panel = NSOpenPanel()
    panel.message = "Choose a .xcworkspace, a .xcodeproj, or a folder containing one"
    panel.prompt = "Open"
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    if panel.runModal() == .OK {
        panel.urls.forEach(store.open)
    }
}
