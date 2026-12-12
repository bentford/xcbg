import SwiftUI

/// The Preferences window (⌘,).
struct PreferencesView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Toggle(isOn: $store.useXcbrc) {
                Text("Use .xcbrc")
                Text("Reads and saves settings in the workspace folder's .xcbrc")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
