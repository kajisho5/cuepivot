import Foundation

/// No device handle, no transport, no command queue. All inputs are synthetic.
public struct Rehearsal: Sendable {
    public enum Scenario: String, Sendable, CaseIterable {
        case normal, silence, disconnect, stall, change
    }

    public private(set) var motion: Motion?
    public private(set) var selected: Cue?
    public private(set) var count = 0
    public private(set) var armed = false
    public private(set) var scenario = Scenario.normal
    private var project: Project
    private var observer: Observer
    private var origin = Pose(0, 0, 1)

    public init(project: Project) throws {
        try project.validate()
        self.project = project
        observer = Observer(count: UInt32(Project.capacity),
                            allowed: Set(project.cues.map { UInt32($0.number - 1) }))
    }

    public mutating func arm() {
        guard motion == nil else { return }
        let idle = Reading(.idle)
        armed = observer.observe(idle, confirmedBy: idle) == .ready
    }

    public mutating func press(_ number: Int, scenario: Scenario, at now: UInt64) {
        guard armed, motion == nil, let cue = project.cues.first(where: { $0.number == number }) else { return }
        let wait = Reading(.waiting, index: UInt32(number - 1))
        guard observer.observe(wait, confirmedBy: wait) == .detected else { return }
        armed = false
        selected = cue
        self.scenario = scenario
        count += 1
        motion = Motion(target: cue.target, at: now)
    }

    public mutating func step(id: UUID, at now: UInt64) {
        guard var move = motion, move.id == id, move.state == .moving else { return }
        defer { motion = move }
        move.tick(at: now)
        guard move.state == .moving else { return }
        let elapsed = now - move.started
        if elapsed >= 300 {
            switch scenario {
            case .silence: return
            case .disconnect: move.abort(.disconnected); return
            case .change:
                let other = Reading(.waiting, index: selected?.number == 1 ? 1 : 0)
                _ = observer.observe(other, confirmedBy: other)
                move.abort(.interrupted)
                return
            case .normal, .stall: break
            }
        }
        // The simulator reports a pose, never a completion event.
        let progress = min(1, Double(elapsed) / 2000)
        let eased = progress * progress * (3 - 2 * progress)
        func value(_ a: Double, _ b: Double) -> Double { a + (b - a) * eased }
        var pose = Pose(value(origin.pan, move.target.pan), value(origin.tilt, move.target.tilt),
                        value(origin.zoom, move.target.zoom))
        if scenario == .stall {
            pose.tilt = move.target.tilt > 0 ? move.target.tilt - 2 : move.target.tilt + 2
        }
        move.receive(id: id, sample: pose, measured: now, now: now)
    }

    public mutating func stop() {
        armed = false
        motion?.abort(.stopUnconfirmed)
    }

    public mutating func acknowledge() {
        guard let motion, motion.state != .moving else { return }
        origin = motion.state == .arrived ? motion.target : Pose(0, 0, 1)
        selected = nil
        self.motion = nil
        armed = false
    }
}
