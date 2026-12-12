import AppKit
import SwiftUI

/// A log pane: the log text, or "No logs" while it's empty.
struct LogPaneView: View {
    let buffer: LogBuffer

    var body: some View {
        LogView(buffer: buffer)
            .overlay(alignment: .topLeading) {
                if buffer.isEmpty {
                    // Same font and position as the first line of log text: the text view's
                    // 8pt inset plus the text container's 5pt line padding
                    Text("No logs")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 13)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Shows a `LogBuffer`. The view reuses one text view: when it shows another buffer
/// (switching workspaces), its layout manager moves to that buffer's text storage.
///
/// Scrolling: the view follows new output while scrolled to the bottom. Scrolling up
/// stops that and keeps the position; scrolling back to the bottom resumes it. Each
/// buffer remembers its own state, so it's kept across workspace switches too.
struct LogView: NSViewRepresentable {
    let buffer: LogBuffer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView

        context.coordinator.attach(textView: textView, scrollView: scrollView)
        context.coordinator.show(buffer)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.show(buffer)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        private weak var textView: NSTextView?
        private weak var scrollView: NSScrollView?
        private weak var buffer: LogBuffer?
        private var observers: [NSObjectProtocol] = []
        /// Set while xcbg scrolls, so its own scrolling isn't mistaken for the user's.
        private var scrollingProgrammatically = false
        private var scrollScheduled = false

        /// How close to the bottom (in points) still counts as "at the bottom".
        private let bottomTolerance: CGFloat = 24

        func attach(textView: NSTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            // The user scrolled (or the clip view was clamped): note whether we're at the bottom
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrolled() }
            })
            // The pane was resized: text reflows, so stay at the bottom if following
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followIfNeeded() }
            })
        }

        func show(_ buffer: LogBuffer) {
            guard buffer !== self.buffer, let textView, let layoutManager = textView.layoutManager else { return }
            self.buffer?.didChange = nil
            self.buffer = buffer
            layoutManager.replaceTextStorage(buffer.storage)
            buffer.didChange = { [weak self] in self?.followIfNeeded() }
            if buffer.followsEnd {
                scrollToEnd()
            } else {
                restore(buffer.scrollOffset)
            }
        }

        func detach() {
            buffer?.didChange = nil
            buffer = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }

        private func scrolled() {
            guard !scrollingProgrammatically, let buffer, let scrollView, let textView else { return }
            let visible = scrollView.contentView.documentVisibleRect
            buffer.followsEnd = visible.maxY >= textView.frame.height - bottomTolerance
            buffer.scrollOffset = visible.origin.y
        }

        /// Scrolls to the end once per run-loop pass, however many chunks arrived.
        private func followIfNeeded() {
            guard buffer?.followsEnd == true, !scrollScheduled else { return }
            scrollScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scrollScheduled = false
                if self.buffer?.followsEnd == true { self.scrollToEnd() }
            }
        }

        private func scrollToEnd() {
            guard let textView, let layoutManager = textView.layoutManager else { return }
            // With non-contiguous layout, lay out the end first so the view's height is right
            let length = textView.textStorage?.length ?? 0
            if length > 0 {
                layoutManager.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1))
            }
            scrollingProgrammatically = true
            textView.scrollToEndOfDocument(nil)
            scrollingProgrammatically = false
            if let scrollView {
                buffer?.scrollOffset = scrollView.contentView.bounds.origin.y
            }
        }

        private func restore(_ offset: CGFloat) {
            guard let scrollView, let textView else { return }
            let maxOffset = max(0, textView.frame.height - scrollView.contentView.bounds.height)
            scrollingProgrammatically = true
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(offset, maxOffset)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            scrollingProgrammatically = false
        }
    }
}
