public enum Playback: String, Sendable {
    case idle, running, waiting
}

public struct Reading: Equatable, Sendable {
    public let state: Playback
    public let index: UInt32?
    public let loop: Bool
    public let recording: Bool

    public init(_ state: Playback, index: UInt32? = nil, loop: Bool = false, recording: Bool = false) {
        self.state = state
        // GetRunStatus has no meaningful index in Idle.
        self.index = state == .idle ? nil : index
        self.loop = loop
        self.recording = recording
    }

    public var number: UInt64? { index.map { UInt64($0) + 1 } }
}

public enum Verdict: String, Sendable {
    case ready, tracking, detected, duplicate, needsIdle, mismatch, unsupported, unstable
}

/// One instance per connection. No timer can reopen a consumed wait.
public struct Observer: Sendable {
    private enum Phase: Equatable {
        case blocked, ready, running(UInt32), consumed(UInt32)
    }
    private var phase = Phase.blocked
    private let count: UInt32
    private let allowed: Set<UInt32>

    public init(count: UInt32, allowed: Set<UInt32>) {
        self.count = count
        self.allowed = allowed
    }

    public mutating func observe(_ first: Reading, confirmedBy second: Reading) -> Verdict {
        guard first == second else { return block(.unstable) }
        guard !first.loop, !first.recording else { return block(.unsupported) }
        if first.state == .idle {
            phase = .ready
            return .ready
        }
        guard let index = first.index, index < count, allowed.contains(index) else {
            return block(.unsupported)
        }
        switch phase {
        case .blocked:
            return .needsIdle
        case .consumed(let previous):
            guard previous == index else { return block(.mismatch) }
            if first.state == .waiting { return .duplicate }
            // Manual resume. Even a second wait in this macro must be ignored.
            return block(.needsIdle)
        case .running(let previous) where previous != index:
            return block(.mismatch)
        case .ready, .running:
            if first.state == .running {
                phase = .running(index)
                return .tracking
            }
            phase = .consumed(index)
            return .detected
        }
    }

    private mutating func block(_ verdict: Verdict) -> Verdict {
        phase = .blocked
        return verdict
    }
}
