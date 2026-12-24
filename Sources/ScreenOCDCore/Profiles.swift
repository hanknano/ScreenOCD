import Foundation

/// One set of matches per set of displays, so home and the office each keep their own.
public struct Profiles: Codable, Equatable {
    public var enabled = true
    public var sets: [String: [Match]] = [:]
    /// What each display was set to before we changed it.
    public var sizesBefore: [String: Mode]?
    public var levelsBefore: [String: Level]?
    /// The brightness and volume keys; needs a permission, so off until asked for.
    public var keys: Bool?
    /// Monitors follow the brightness of an Apple display; how, for each monitor.
    public var following: Bool?
    public var follows: [String: Follow]?

    public init() {}

    public static func key(_ d: [Display]) -> String { d.map(\.id).sorted().joined(separator: " + ") }

    public static func load(_ url: URL) throws -> Profiles {
        guard FileManager.default.fileExists(atPath: url.path) else { return Profiles() }
        return try JSONDecoder().decode(Profiles.self, from: Data(contentsOf: url))
    }

    public func save(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
