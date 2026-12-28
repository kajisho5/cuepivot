import Foundation

public struct Pose: Codable, Equatable, Sendable {
    public var pan: Double
    public var tilt: Double
    public var zoom: Double

    public init(_ pan: Double, _ tilt: Double, _ zoom: Double) {
        self.pan = pan
        self.tilt = tilt
        self.zoom = zoom
    }

    // Bounds of the simulator only. Do not use as device capabilities.
    var valid: Bool {
        (-180...180).contains(pan) && (-90...90).contains(tilt) && (1...12).contains(zoom)
    }

    func near(_ other: Pose, degrees: Double, magnification: Double) -> Bool {
        let difference = abs(pan - other.pan)
        return min(difference, 360 - difference) <= degrees &&
            abs(tilt - other.tilt) <= degrees && abs(zoom - other.zoom) <= magnification
    }
}

public struct Cue: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var number: Int
    public var name: String
    public var target: Pose

    public init(id: UUID = UUID(), number: Int, name: String, target: Pose) {
        self.id = id
        self.number = number
        self.name = name
        self.target = target
    }
}

public struct Project: Equatable, Codable, Sendable {
    public enum Issue: Error, Equatable {
        case version, count, number, duplicate, name, target, changed
    }

    public static let capacity = 100
    public let version: Int
    public private(set) var revision: UInt64
    public var cues: [Cue]

    public init(cues: [Cue]) {
        version = 1
        revision = 0
        self.cues = cues
    }

    public static let example = Project(cues: [
        Cue(number: 1, name: "会場全景", target: Pose(0, 0, 1)),
        Cue(number: 2, name: "演台の寄り", target: Pose(14, -3, 2))
    ])

    public func validate() throws {
        guard version == 1, revision < UInt64.max else { throw Issue.version }
        guard (1...Self.capacity).contains(cues.count) else { throw Issue.count }
        var ids = Set<UUID>()
        var numbers = Set<Int>()
        for cue in cues {
            guard (1...Self.capacity).contains(cue.number) else { throw Issue.number }
            guard ids.insert(cue.id).inserted, numbers.insert(cue.number).inserted else {
                throw Issue.duplicate
            }
            guard (1...24).contains(cue.name.count),
                  cue.name == cue.name.trimmingCharacters(in: .whitespacesAndNewlines),
                  cue.name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Issue.name }
            guard cue.target.valid else { throw Issue.target }
        }
    }

    public static func load(from url: URL) throws -> Project {
        let project: Project
        do {
            project = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return .example
        }
        try project.validate()
        return project
    }

    // Only the simulator's cues are persisted. Never persist an active session.
    public func save(to url: URL) throws -> Project {
        try validate()
        guard try Self.load(from: url).revision == revision else { throw Issue.changed }
        var next = self
        next.revision += 1
        try next.validate()
        let data = try JSONEncoder().encode(next)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return next
    }
}
