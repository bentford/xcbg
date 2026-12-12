import SwiftUI
import XcbgCore

/// A popover list with a search field, matching like xcb's terminal picker: type part of
/// a name or version ("17 pro", "ipad", "26.2") or a list number. ↑/↓ move, Return picks,
/// Esc closes. Used for both simulators and schemes.
///
/// With `multiple`, rows have checkboxes: clicking or Return toggles a row and the
/// popover stays open. The first item in `selectedIDs` is marked primary.
struct SearchablePicker: View {
    struct Item: Identifiable {
        let id: String
        let label: String
        var badge: String?
    }

    let items: [Item]
    let selectedIDs: [String]
    var multiple = false
    let prompt: String
    var isLoading = false
    var onRefresh: (() -> Void)?
    let onChoose: (String) -> Void

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool

    private var matches: [Int] {
        PickerMatch.matches(query, in: items.map(\.label))
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField(prompt, text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .padding(10)
                .onSubmit(chooseHighlighted)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onChange(of: query) { highlighted = 0 }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.element) { position, index in
                            row(index: index, highlighted: position == highlighted)
                                .id(index)
                                .onTapGesture { onChoose(items[index].id) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: highlighted) {
                    if matches.indices.contains(highlighted) {
                        proxy.scrollTo(matches[highlighted])
                    }
                }
            }

            Divider()

            HStack {
                Text(matches.count == items.count ? "\(items.count) items" : "\(matches.count) of \(items.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                if let onRefresh {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh")
                    .disabled(isLoading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .frame(width: 400, height: 440)
        .onAppear {
            searchFocused = true
            if let selectedID = selectedIDs.first, let index = items.firstIndex(where: { $0.id == selectedID }) {
                highlighted = matches.firstIndex(of: index) ?? 0
            }
        }
    }

    private func row(index: Int, highlighted: Bool) -> some View {
        let item = items[index]
        let selected = selectedIDs.contains(item.id)
        return HStack(spacing: 8) {
            if multiple {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(highlighted ? .white : selected ? Color.accentColor : .secondary)
            }
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(highlighted ? .white.opacity(0.8) : .secondary)
                .frame(width: 28, alignment: .trailing)
            Text(item.label)
                .lineLimit(1)
            Spacer()
            if let badge = item.badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(highlighted ? Color.white.opacity(0.25) : Color.green.opacity(0.2)))
            }
            if multiple, selectedIDs.count > 1, selectedIDs.first == item.id {
                Text("Primary")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(highlighted ? .white : .secondary)
            }
            if !multiple, selected {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .foregroundStyle(highlighted ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor : .clear))
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private func move(_ offset: Int) {
        guard !matches.isEmpty else { return }
        highlighted = min(max(highlighted + offset, 0), matches.count - 1)
    }

    private func chooseHighlighted() {
        guard matches.indices.contains(highlighted) else { return }
        onChoose(items[matches[highlighted]].id)
    }
}
