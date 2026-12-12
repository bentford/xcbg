import AppKit
import Observation
import XcbgCore

/// One workspace's log: an NSTextStorage that the log view displays directly, so
/// switching workspaces just swaps storages and appending never copies the whole log.
@MainActor
@Observable
final class LogBuffer {
    /// Drives the "No logs" placeholder; the only property SwiftUI observes.
    private(set) var isEmpty = true

    @ObservationIgnored let storage = NSTextStorage()
    @ObservationIgnored private var parser = ANSIParser()
    /// Bytes after the last newline, held back so a line (or a UTF-8 character, or an
    /// escape sequence) split across two reads is decoded whole.
    @ObservationIgnored private var pending = Data()
    @ObservationIgnored private let maxCharacters = 2_000_000

    /// Set by the log view showing this buffer: called after each change, to follow the end.
    @ObservationIgnored var didChange: (() -> Void)?

    /// Scroll state, kept here rather than in the view so it survives switching
    /// workspaces: whether the view follows new output, and if not, where it was left.
    @ObservationIgnored var followsEnd = true
    @ObservationIgnored var scrollOffset: CGFloat = 0

    func append(_ data: Data) {
        pending.append(data)
        guard let newline = pending.lastIndex(of: 0x0A) else {
            // No newline yet: wait for one, unless a single line is getting very long
            if pending.count > 16_384 { flush() }
            return
        }
        let complete = pending[...newline]
        pending = Data(pending[pending.index(after: newline)...])
        appendText(String(decoding: complete, as: UTF8.self))
    }

    /// Writes out any partial last line, e.g. when the process exits.
    func flush() {
        guard !pending.isEmpty else { return }
        let text = String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        appendText(text)
    }

    /// A line from xcbg itself (not xcb), such as "▶ xcb build run …" or an exit status.
    func appendNote(_ text: String, color: NSColor = .secondaryLabelColor) {
        flush()
        parser.reset()
        let font = NSFont.monospacedSystemFont(ofSize: parser.fontSize, weight: .semibold)
        let prefix = storage.length > 0 && !storage.string.hasSuffix("\n") ? "\n" : ""
        change {
            storage.append(NSAttributedString(string: prefix + text + "\n", attributes: [.font: font, .foregroundColor: color]))
        }
    }

    func clear() {
        pending.removeAll()
        parser.reset()
        change { storage.setAttributedString(NSAttributedString()) }
        followsEnd = true
    }

    private func appendText(_ text: String) {
        let attributed = parser.attributed(text)
        guard attributed.length > 0 else { return }
        change {
            storage.append(attributed)
            trimIfNeeded()
        }
    }

    /// Drops the oldest fifth of the log, at a line boundary, once it gets too long.
    private func trimIfNeeded() {
        guard storage.length > maxCharacters else { return }
        let string = storage.string as NSString
        let target = storage.length - maxCharacters * 4 / 5
        let lineEnd = string.range(of: "\n", options: [], range: NSRange(location: target, length: string.length - target))
        let cut = lineEnd.location == NSNotFound ? target : lineEnd.location + 1
        storage.deleteCharacters(in: NSRange(location: 0, length: cut))
    }

    private func change(_ body: () -> Void) {
        storage.beginEditing()
        body()
        storage.endEditing()
        if isEmpty != (storage.length == 0) { isEmpty = storage.length == 0 }
        didChange?()
    }
}
