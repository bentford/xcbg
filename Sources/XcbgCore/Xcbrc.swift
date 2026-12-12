import Foundation

/// Reading and updating `.xcbrc`, compatible with xcb's `ConfigFile`
/// (~/Devel/xcb/Sources/XCBCore/ConfigFile.swift): shell-style KEY="VALUE" lines.
public enum Xcbrc {
    /// Parses KEY=VALUE lines, stripping one layer of surrounding quotes, like xcb.
    /// Blank lines, comments, and lines without `=` are ignored.
    public static func parse(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let (key, value) = entry(raw) else { continue }
            values[key] = value
        }
        return values
    }

    /// The file with each key set to its value, or removed if the value is empty.
    /// Unlike xcb (which moves a changed key to the end), keys stay on their line, and
    /// comments and other keys are kept, so the file diffs cleanly. New keys are appended.
    public static func updating(_ text: String, with changes: [(key: String, value: String)]) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        for (key, value) in changes {
            let matches = lines.indices.filter { entry(lines[$0])?.key == key }
            let replacement = "\(key)=\"\(value)\""
            if let first = matches.first, !value.isEmpty {
                lines[first] = replacement
            }
            // Drop the key's other lines (all of them when removing it), last first
            for index in matches.dropFirst(value.isEmpty ? 0 : 1).reversed() {
                lines.remove(at: index)
            }
            if matches.isEmpty, !value.isEmpty {
                lines.append(replacement)
            }
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    /// Comma-separated IDs, blanks dropped (SIMULATOR_IDS).
    public static func idList(_ value: String?) -> [String] {
        (value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func entry(_ raw: Substring) -> (key: String, value: String)? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { return nil }
        if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = String(line[..<eq])
        var value = String(line[line.index(after: eq)...])
        if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
            value = String(value.dropFirst().dropLast())
        }
        return (key, value)
    }

    private static func entry(_ line: String) -> (key: String, value: String)? {
        entry(Substring(line))
    }
}
