import Foundation

/// Text matching for the simulator picker, ported from xcb's `PickerMatch`
/// (~/Devel/xcb/Sources/XCBCore/PickerMatch.swift) so the search behaves the same
/// in the app as in `xcb select simulator`.
public enum PickerMatch {
    /// Labels with a short ID suffix added where two or more are identical, such as
    /// "iPhone 17 (iOS 26.2) [1A2B]", so each row can be told apart and matched by typing.
    public static func distinct(_ labels: [String], ids: [String]) -> [String] {
        precondition(labels.count == ids.count)
        var result = labels
        for indices in Dictionary(grouping: labels.indices, by: { labels[$0] }).values where indices.count > 1 {
            let groupIDs = indices.map { ids[$0] }
            let longest = groupIDs.map(\.count).max() ?? 0
            let length = (min(4, longest)...max(longest, 1)).first { n in
                Set(groupIDs.map { $0.suffix(n) }).count == groupIDs.count
            } ?? longest
            for index in indices {
                result[index] += " [\(ids[index].suffix(length))]"
            }
        }
        return result
    }

    /// Indices of `labels` that match `query`, best first. Every word of the query must
    /// appear in the label, ignoring case. If the query is a valid list number, that item
    /// comes first. An empty query matches all.
    ///
    /// Closer matches rank higher, keeping list order within each rank:
    /// 1. the whole query appears as typed
    /// 2. every word starts a word in the label
    /// 3. every word appears anywhere
    public static func matches(_ query: String, in labels: [String]) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Array(labels.indices) }
        let phrase = trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let words = phrase.split(separator: " ").map(String.init)
        let ranked = labels.indices.compactMap { index -> (rank: Int, index: Int)? in
            let label = labels[index]
            guard words.allSatisfy({ label.localizedCaseInsensitiveContains($0) }) else { return nil }
            if label.localizedCaseInsensitiveContains(phrase) { return (0, index) }
            if words.allSatisfy({ startsWord(label, $0) }) { return (1, index) }
            return (2, index)
        }
        var result = ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.index)
        if let number = number(trimmed, count: labels.count) {
            result.removeAll { $0 == number }
            result.insert(number, at: 0)
        }
        return result
    }

    /// Whether `word` appears in `label` (any case) at the start of a word.
    public static func startsWord(_ label: String, _ word: String) -> Bool {
        var searchStart = label.startIndex
        while let found = label.range(of: word, options: .caseInsensitive, range: searchStart..<label.endIndex) {
            if found.lowerBound == label.startIndex { return true }
            let before = label[label.index(before: found.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            searchStart = label.index(after: found.lowerBound)
        }
        return false
    }

    /// The 0-based index for a 1-based list number, or nil if `query` isn't one.
    /// A leading `#` (`#17`) also works.
    public static func number(_ query: String, count: Int) -> Int? {
        let digits = query.hasPrefix("#") ? query.dropFirst() : Substring(query)
        guard count > 0, !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }),
              let number = Int(digits), (1...count).contains(number) else { return nil }
        return number - 1
    }
}
