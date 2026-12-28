import Foundation
import Testing
import CueCore

private let target = Pose(14, -3, 2)

@Test func requiresStableFeedbackAcrossAllAxes() {
    var motion = Motion(target: target, at: 1000)
    for time: UInt64 in [1100, 1200, 1300, 1400] {
        motion.receive(id: motion.id, sample: target, measured: time, now: time)
    }
    #expect(motion.state == .moving)
    for (i, bad) in [Pose(14, -3, 1), Pose(14.4, -3, 2), Pose(14, -2, 2), nil].enumerated() {
        let time = UInt64(1500 + i * 100)
        motion.receive(id: motion.id, sample: bad, measured: time, now: time)
        #expect(motion.state == .moving)
    }
    for time: UInt64 in [1900, 2100, 2300] {
        motion.receive(id: motion.id, sample: target, measured: time, now: time)
    }
    #expect(motion.state == .arrived)
}

@Test func stalePartialAndInvalidSamples() {
    for invalid in [Pose(.nan, 0, 1), Pose(0, 0, .infinity), nil] {
        var m = Motion(target: target, at: 0)
        m.receive(id: m.id, sample: target, measured: 1, now: 1)
        m.receive(id: m.id, sample: invalid, measured: 100, now: 100)
        m.receive(id: m.id, sample: target, measured: 401, now: 401)
        #expect(m.state == .moving)
        m.receive(id: m.id, sample: target, measured: 401, now: 450)
        m.receive(id: m.id, sample: target, measured: 400, now: 460)
        m.receive(id: m.id, sample: target, measured: 800, now: 500)
        #expect(m.current == nil)
        m.receive(id: m.id, sample: target, measured: 902, now: 902)
        #expect(m.state == .unconfirmed)
        #expect(m.current == nil)
    }
}

@Test func panWrapAndDeadline() {
    var wrapped = Motion(target: Pose(180, 0, 1), at: 0)
    var late = Motion(target: target, at: 0)
    for t in stride(from: UInt64(100), through: 5000, by: 100) {
        wrapped.receive(id: wrapped.id, sample: Pose(-180, 0, 1), measured: t, now: t)
        let sample = t < 4600 ? Pose(5, 0, 1) : target
        late.receive(id: late.id, sample: sample, measured: t, now: t)
    }
    #expect(wrapped.state == .arrived)
    #expect(late.state == .unconfirmed)
}

@Test func manualRecoveryAndDuplicatePress() throws {
    var rig = try Rehearsal(project: .example)
    rig.press(1, scenario: .normal, at: 0)
    #expect(rig.count == 0)
    rig.arm()
    rig.press(3, scenario: .normal, at: 0)
    rig.press(2, scenario: .normal, at: 0)
    let old = try #require(rig.motion?.id)
    rig.acknowledge()
    for _ in 0..<10 { rig.press(1, scenario: .normal, at: 500) }
    #expect(rig.count == 1)
    #expect(rig.selected?.number == 2)
    rig.stop()
    rig.arm()
    rig.step(id: old, at: 2000)
    #expect(rig.motion?.state == .stopUnconfirmed)
    #expect(!rig.armed)
    rig.acknowledge()
    #expect(!rig.armed)
    rig.arm()
    rig.press(1, scenario: .normal, at: 2100)
    rig.step(id: old, at: 9999)
    #expect(rig.motion?.state == .moving)
    #expect(rig.motion?.current == nil)
    #expect(rig.count == 2)
}

@Test func allScenarios() throws {
    let scenarios: [(Rehearsal.Scenario, Motion.State)] = [
        (.normal, .arrived), (.silence, .unconfirmed), (.disconnect, .disconnected),
        (.stall, .unconfirmed), (.change, .interrupted)
    ]
    for number in [1, 2] {
        for (scenario, expected) in scenarios {
            var rig = try Rehearsal(project: .example)
            rig.arm()
            rig.press(number, scenario: scenario, at: 0)
            let id = try #require(rig.motion?.id)
            for t in stride(from: UInt64(100), through: 6000, by: 100) { rig.step(id: id, at: t) }
            #expect(rig.motion?.state == expected)
            #expect(!rig.armed)
            #expect(rig.count == 1)
            if expected != .arrived { #expect(rig.motion?.current == nil) }
        }
    }
}

@Test func repeatedSameAndAlternatingMacros() throws {
    var rig = try Rehearsal(project: .example)
    var previous = UUID()
    for turn in 1...1000 {
        let number = (turn / 2) % 2 + 1
        rig.arm()
        rig.press(number, scenario: .normal, at: 0)
        let id = try #require(rig.motion?.id)
        rig.step(id: previous, at: 10_000)
        rig.press(3 - number, scenario: .normal, at: 50)
        for t in stride(from: UInt64(100), through: 3000, by: 100) { rig.step(id: id, at: t) }
        #expect(rig.selected?.number == number)
        #expect(rig.motion?.state == .arrived)
        #expect(rig.count == turn)
        rig.acknowledge()
        previous = id
    }
}
