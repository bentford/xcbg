import Foundation

public struct Simulator: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// iOS version, such as "26.2".
    public let os: String
    public let isBooted: Bool

    public init(id: String, name: String, os: String, isBooted: Bool) {
        self.id = id
        self.name = name
        self.os = os
        self.isBooted = isBooted
    }

    /// Same wording as xcb's picker: "iPhone 17 (iOS 26.2)".
    public var label: String { "\(name) (iOS \(os))" }
}

public enum SimulatorList {
    /// iOS simulators from `xcrun simctl list devices available -j`, sorted like xcb:
    /// newest iOS first, then by name in natural order, then by ID.
    public static func parse(_ data: Data) throws -> [Simulator] {
        let list = try JSONDecoder().decode(SimctlList.self, from: data)
        var simulators: [Simulator] = []
        for (runtime, entries) in list.devices {
            guard let os = iOSVersion(runtime: runtime) else { continue }
            for entry in entries where entry.isAvailable ?? true {
                simulators.append(Simulator(id: entry.udid, name: entry.name, os: os, isBooted: entry.state == "Booted"))
            }
        }
        return sorted(simulators)
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-2" -> "26.2"; nil for other platforms.
    static func iOSVersion(runtime: String) -> String? {
        guard let range = runtime.range(of: ".iOS-") else { return nil }
        return runtime[range.upperBound...].replacingOccurrences(of: "-", with: ".")
    }

    public static func sorted(_ simulators: [Simulator]) -> [Simulator] {
        simulators.sorted { a, b in
            let order = compareVersions(a.os, b.os)
            if order != .orderedSame { return order == .orderedDescending }
            let name = a.name.localizedStandardCompare(b.name)
            if name != .orderedSame { return name == .orderedAscending }
            return a.id < b.id
        }
    }

    public static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }
        let right = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : 0
            let r = i < right.count ? right[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// Picker labels, with an ID suffix where two simulators share a name and OS.
    public static func labels(_ simulators: [Simulator]) -> [String] {
        PickerMatch.distinct(simulators.map(\.label), ids: simulators.map(\.id))
    }

    private struct SimctlList: Decodable {
        let devices: [String: [Entry]]
        struct Entry: Decodable {
            let udid: String
            let name: String
            let state: String
            let isAvailable: Bool?
        }
    }
}

public enum SchemeList {
    /// Schemes from `xcodebuild -workspace <path> -list -json`. Tolerates text before the JSON.
    public static func parse(_ output: String) -> [String] {
        guard let start = output.firstIndex(of: "{"),
              let data = String(output[start...]).data(using: .utf8),
              let list = try? JSONDecoder().decode(Listing.self, from: data) else { return [] }
        return list.workspace?.schemes ?? list.project?.schemes ?? []
    }

    private struct Listing: Decodable {
        struct Container: Decodable { let schemes: [String]? }
        let workspace: Container?
        let project: Container?
    }
}
