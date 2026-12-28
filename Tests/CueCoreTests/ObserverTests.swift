import Testing
@testable import CueCore

private let idle = Reading(.idle, index: .max)
private let a = Reading(.waiting, index: 0)
private let b = Reading(.waiting, index: 1)
private let run = Reading(.running, index: 0)

private func results(_ events: [Reading]) -> [Verdict] {
    var observer = Observer(count: 2, allowed: [0, 1])
    return events.map { observer.observe($0, confirmedBy: $0) }
}

@Test func existingWaitAndReconnect() {
    for _ in 0..<2 {
        #expect(results([run, a, idle, b]) == [.needsIdle, .needsIdle, .ready, .detected])
    }
}

@Test func onePerIdle() {
    let events = [idle, run] + Array(repeating: a, count: 10) + [run, a, idle, a]
    let expected: [Verdict] = [.ready, .tracking, .detected] + Array(repeating: .duplicate, count: 9)
        + [.needsIdle, .needsIdle, .ready, .detected]
    #expect(results(events) == expected)
}

@Test func differentIndex() {
    #expect(results([idle, run, b, a, idle, a, b, b]) ==
            [.ready, .tracking, .mismatch, .needsIdle, .ready, .detected, .mismatch, .needsIdle])
}

@Test func invalidOrUnassigned() {
    for bad in [Reading(.waiting, index: 0, loop: true), Reading(.idle, recording: true),
                Reading(.running, index: 0, recording: true), Reading(.waiting),
                Reading(.waiting, index: 2), Reading(.waiting, index: .max)] {
        #expect(results([idle, bad, a]) == [.ready, .unsupported, .needsIdle])
    }
    var observer = Observer(count: 10, allowed: [0])
    #expect(observer.observe(idle, confirmedBy: idle) == .ready)
    #expect(observer.observe(b, confirmedBy: b) == .unsupported)
}

@Test func inconsistentReads() {
    var observer = Observer(count: 2, allowed: [0, 1])
    #expect(observer.observe(idle, confirmedBy: idle) == .ready)
    #expect(observer.observe(a, confirmedBy: b) == .unstable)
    #expect(observer.observe(b, confirmedBy: b) == .needsIdle)
    #expect(observer.observe(idle, confirmedBy: a) == .unstable)
    #expect(observer.observe(a, confirmedBy: a) == .needsIdle)
}

@Test func boundariesAndTrace() {
    #expect(idle.number == nil)
    #expect(a.number == 1)
    #expect(b.number == 2)
    var trace = Trace(source: .demo, capacity: 2, allowed: [0, 1], limit: 2)
    for e in [idle, b, b] {
        _ = trace.record(e, e, at: 10, notified: 5, signals: 2)
    }
    #expect(trace.omitted == 1)
    #expect(trace.detections == 1)
    #expect(trace.rows.first == "demo,2,2,5,2,10,waiting,1,2,false,false,waiting,1,2,false,false,detected")
    #expect(trace.csv.split(separator: "\n").count == 3)
    #expect(trace.csv.split(separator: "\n").allSatisfy { $0.split(separator: ",").count == 17 })
}
