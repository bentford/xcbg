import Foundation

/// Widths of side-by-side log panes, as fractions of the total that add up to 1.
/// Fractions rather than points, so resizing the window keeps each pane's share.
public enum PaneLayout {
    /// The saved fractions if they fit `count` panes, otherwise equal shares.
    public static func fractions(saved: [Double], count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let total = saved.reduce(0, +)
        guard saved.count == count, total > 0, saved.allSatisfy({ $0 > 0 }) else {
            return equal(count)
        }
        return saved.map { $0 / total }
    }

    public static func equal(_ count: Int) -> [Double] {
        count > 0 ? Array(repeating: 1 / Double(count), count: count) : []
    }

    /// Moves the divider after pane `divider` by `delta` (a fraction of the total width):
    /// the pane on its left grows and the one on its right shrinks by the same amount,
    /// neither going below `minimum`. Other panes don't change.
    public static func resize(_ fractions: [Double], divider: Int, by delta: Double, minimum: Double) -> [Double] {
        guard fractions.indices.contains(divider), fractions.indices.contains(divider + 1) else { return fractions }
        let pair = fractions[divider] + fractions[divider + 1]
        let floor = min(minimum, pair / 2)
        let left = min(max(fractions[divider] + delta, floor), pair - floor)
        var result = fractions
        result[divider] = left
        result[divider + 1] = pair - left
        return result
    }
}
