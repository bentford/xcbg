import AppKit
import SwiftUI
import XcbgCore

/// Side-by-side panes sized by fractions of the width, with draggable dividers.
///
/// SwiftUI's HSplitView can't be given sizes or report them, so it can neither split
/// equally nor remember a ratio. Here each pane's share is kept as a fraction, so
/// resizing the window keeps the ratio. A drag changes the two panes next to the divider
/// and is reported through `onResize` when it ends; double-clicking a divider evens out
/// every pane.
struct ProportionalSplitView<Content: View>: View {
    let count: Int
    /// Saved fractions; ignored (equal shares instead) if they don't fit `count`.
    let savedFractions: [Double]
    let onResize: ([Double]) -> Void
    @ViewBuilder let content: (Int) -> Content

    /// The fractions while a divider is being dragged, and those at the drag's start.
    @State private var dragFractions: [Double]?
    @State private var dragStart: [Double]?

    private let dividerWidth: CGFloat = 1
    private let minimumPaneWidth: CGFloat = 160

    var body: some View {
        GeometryReader { geometry in
            let available = max(geometry.size.width - dividerWidth * CGFloat(count - 1), 1)
            let fractions = dragFractions ?? PaneLayout.fractions(saved: savedFractions, count: count)
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    content(index)
                        .frame(width: available * fractions[index])
                    if index < count - 1 {
                        divider(after: index, fractions: fractions, available: available)
                    }
                }
            }
        }
    }

    private func divider(after index: Int, fractions: [Double], available: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: dividerWidth)
            .overlay {
                // A wider, invisible grab area centered on the 1pt line
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStart ?? fractions
                                dragStart = start
                                dragFractions = PaneLayout.resize(
                                    start, divider: index,
                                    by: value.translation.width / available,
                                    minimum: minimumPaneWidth / available
                                )
                            }
                            .onEnded { _ in
                                if let final = dragFractions { onResize(final) }
                                dragFractions = nil
                                dragStart = nil
                            }
                    )
                    .onTapGesture(count: 2) {
                        onResize(PaneLayout.equal(count))
                    }
            }
            .zIndex(1)
    }
}
