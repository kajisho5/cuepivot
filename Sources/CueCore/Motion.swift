import Foundation

/// A single simulated move. Times are monotonic milliseconds, never wall time.
public struct Motion: Sendable {
    public enum State: Equatable, Sendable {
        case moving, arrived, unconfirmed, disconnected, stopUnconfirmed, interrupted
    }

    public let id: UUID
    public let target: Pose
    public let started: UInt64
    public private(set) var state = State.moving
    public private(set) var current: Pose?
    private var stableSince: UInt64?
    private var anchor: Pose?
    private var lastSample: UInt64
    private var lastTick: UInt64

    // Synthetic thresholds for rehearsal. Require calibration before hardware use.
    private static let freshness: UInt64 = 500
    private static let stable: UInt64 = 400
    private static let deadline: UInt64 = 5000

    public init(target: Pose, at now: UInt64) {
        id = UUID()
        self.target = target
        started = now
        lastSample = now
        lastTick = now
    }

    public mutating func tick(at now: UInt64) {
        guard state == .moving else { return }
        guard now >= lastTick, now - started < Self.deadline,
              now - lastSample <= Self.freshness else {
            abort(.unconfirmed)
            return
        }
        lastTick = now
    }

    public mutating func receive(id: UUID, sample: Pose?, measured: UInt64, now: UInt64) {
        guard id == self.id, state == .moving else { return }
        tick(at: now)
        guard state == .moving else { return }
        guard let sample, sample.valid, target.valid, measured > lastSample, measured <= now else {
            stableSince = nil
            anchor = nil
            current = nil
            return
        }
        lastSample = measured
        current = sample
        guard sample.near(target, degrees: 0.5, magnification: 0.05) else {
            anchor = nil
            stableSince = nil
            return
        }
        guard let anchor, let stableSince, sample.near(anchor, degrees: 0.1, magnification: 0.01) else {
            self.anchor = sample
            self.stableSince = measured
            return
        }
        if measured - stableSince >= Self.stable { state = .arrived }
    }

    public mutating func abort(_ reason: State) {
        guard state == .moving, reason != .moving, reason != .arrived else { return }
        state = reason
        current = nil
    }
}
