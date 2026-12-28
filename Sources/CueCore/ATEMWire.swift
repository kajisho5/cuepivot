import Foundation

// Wire format reference: Sofie-Automation/sofie-atem-connection (MIT).
// See docs/licenses/atem-connection.txt. No switcher control commands.
public struct ATEMProfile: Equatable, Sendable {
    public struct Macro: Equatable, Sendable {
        public let name: String
        public let used: Bool
        public let unsupported: Bool
        public var eligible: Bool { used && !unsupported }
        public init(name: String, used: Bool, unsupported: Bool) {
            self.name = name
            self.used = used
            self.unsupported = unsupported
        }
    }
    public var product: String?
    public var macros: [UInt32: Macro] = [:]
    public init() {}
}

public struct ATEMWire {
    public static let hello: [UInt8] = [
        0x10, 0x14, 0x53, 0xab, 0, 0, 0, 0, 0, 0x3a, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0
    ]
    public enum Failure: Error { case malformed, session, sequence, initialization }
    public struct Update {
        public let ack: [UInt8]?
        public let capacity: UInt32?
        public let readings: [Reading]
        public fileprivate(set) var profile: ATEMProfile? = nil
    }

    private var profile = ATEMProfile()
    private var session: UInt16?
    private var last: UInt16?
    private var initialized = false
    private var capacity: UInt32?
    private var recording: Bool?
    private var playback: Playback?
    private var index: UInt32?
    private var loop = false

    public init() {}

    public mutating func receive(_ bytes: [UInt8]) throws -> Update {
        func word(_ i: Int) -> UInt16 { UInt16(bytes[i]) << 8 | UInt16(bytes[i+1]) }
        guard bytes.count >= 12, word(0) & 0x7ff == bytes.count else { throw Failure.malformed }
        let flags = bytes[0] >> 3
        let sid = word(2)
        let sequence = word(10)
        let ack: [UInt8] = [0x80, 12, bytes[2], bytes[3], bytes[10], bytes[11], 0, 0, 0, 0, 0, 0]
        if flags & 2 != 0 {
            guard session == nil, last == nil else { throw Failure.session }
            session = sid
            last = sequence
            return Update(ack: ack, capacity: nil, readings: [])
        }
        guard let last, sequence < 32768 else { throw Failure.session }
        guard flags & 1 != 0 else { return Update(ack: nil, capacity: nil, readings: []) }
        // The initial dump may use a different ID from the hello reply.
        guard !initialized || session == sid else { throw Failure.session }
        session = sid
        if sequence == last { return Update(ack: ack, capacity: nil, readings: []) }
        guard sequence == (last &+ 1) % 32768 else { throw Failure.sequence }
        self.last = sequence
        func label(_ start: Int, _ count: Int) -> String {
            let raw = bytes[start..<(start + count)].prefix(while: { $0 != 0 })
            return String(decoding: raw, as: UTF8.self)
                .components(separatedBy: .controlCharacters).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let previous = profile
        var offset = 12
        var updates: [Reading] = []
        var connected: UInt32?
        while offset < bytes.count {
            guard bytes.count - offset >= 8 else { throw Failure.malformed }
            let length = Int(word(offset))
            guard length >= 8, length <= bytes.count - offset else { throw Failure.malformed }
            let data = offset + 8
            let tag = String(decoding: bytes[offset+4..<data], as: UTF8.self)
            offset += length
            switch tag {
            case "_pin":
                guard length >= 49 else { throw Failure.malformed }
                profile.product = label(data, 40)
                continue
            case "MPrp":
                guard length >= 16 else { throw Failure.malformed }
                let slot = UInt32(word(data))
                let nameLength = Int(word(data + 4))
                guard nameLength + Int(word(data + 6)) <= length - 16 else { throw Failure.malformed }
                if slot < 2 {
                    profile.macros[slot] = .init(name: label(data + 8, nameLength),
                                                used: bytes[data + 2] != 0,
                                                unsupported: bytes[data + 3] != 0)
                }
                continue
            case "_MAC":
                guard length >= 9, !initialized, bytes[data] > 0 else { throw Failure.initialization }
                capacity = UInt32(bytes[data])
            case "MRcS":
                guard length >= 12 else { throw Failure.malformed }
                recording = bytes[data] != 0
            case "MRPr":
                guard length >= 12, bytes[data] <= 3 else { throw Failure.malformed }
                let state = bytes[data]
                playback = state & 2 != 0 ? .waiting : (state == 1 ? .running : .idle)
                loop = bytes[data+1] != 0
                index = UInt32(word(data+2))
            case "InCm":
                guard !initialized, let capacity, playback != nil, recording != nil else {
                    throw Failure.initialization
                }
                initialized = true
                connected = capacity
            default: continue
            }
            if initialized, let playback, let recording {
                updates.append(Reading(playback, index: index, loop: loop, recording: recording))
            }
        }
        // Apply a changed assignment before any wait carried in this packet.
        var update = Update(ack: ack, capacity: connected, readings: updates)
        if initialized && (connected != nil || previous != profile) { update.profile = profile }
        return update
    }
}
