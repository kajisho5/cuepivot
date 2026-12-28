import CueCore
import Testing

private func packet(_ sequence: UInt8, _ body: [UInt8], session: UInt8 = 9) -> [UInt8] {
    [8, UInt8(12 + body.count), 0, session, 0, 0, 0, 0, 0, 0, 0, sequence] + body
}

private func command(_ tag: String, _ bytes: [UInt8] = []) -> [UInt8] {
    [0, UInt8(bytes.count + 8), 0, 0] + Array(tag.utf8) + bytes
}

private let welcome: [UInt8] = [16, 20, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0]
private let initial = command("_MAC", [100, 0, 0, 0]) + command("MRcS", [0, 0, 255, 255])
private let waiting = command("MRPr", [3, 0, 0, 1])
private let idle = command("MRPr", [0, 0, 255, 255])

@Test func processDumpAsOneBaseline() throws {
    var wire = ATEMWire()
    let hello = try wire.receive(welcome)
    #expect(hello.ack == [128,12,0,1,0,0,0,0,0,0,0,0])
    let dump = try wire.receive(packet(1, initial + idle + waiting))
    #expect(dump.readings.isEmpty)
    let update = try wire.receive(packet(2, command("InCm")))
    #expect(update.capacity == 100)
    #expect(update.readings == [Reading(.waiting, index: 1)])
    var observer = Observer(count: 100, allowed: [0, 1])
    let changes = try wire.receive(packet(3, idle + command("MRPr", [1,0,0,1]) + waiting))
    let results = (update.readings + changes.readings).map { observer.observe($0, confirmedBy: $0) }
    #expect(results == [.needsIdle, .ready, .tracking, .detected])
    let retransmission = try wire.receive(packet(3, waiting))
    #expect(retransmission.readings.isEmpty)
    #expect(retransmission.ack == [128,12,0,9,0,3,0,0,0,0,0,0])
    let record = try wire.receive(packet(4, command("MRcS", [1,0,0,0])))
    #expect(record.readings.first?.recording == true)
}

@Test func failClosedOnGapsAndBadPackets() throws {
    for bad in [packet(3, waiting), packet(2, waiting, session: 10), welcome, packet(2, [0,0]),
                packet(2, command("MRPr", [2])), packet(2, command("MRPr", [4,0,0,1]))] {
        var wire = ATEMWire()
        _ = try wire.receive(welcome)
        _ = try wire.receive(packet(1, initial + idle + command("InCm")))
        #expect(throws: ATEMWire.Failure.self) { try wire.receive(bad) }
    }
    var wire = ATEMWire()
    _ = try wire.receive(welcome)
    #expect(throws: ATEMWire.Failure.initialization) { try wire.receive(packet(1, command("InCm"))) }
}

@Test func productAndMacroMetadata() throws {
    var wire = ATEMWire()
    _ = try wire.receive(welcome)
    let name = Array("演台".utf8)
    let macro = command("MPrp", [0,1,1,0,0,6,0,2] + name + [65,66])
    let model = command("_pin", Array("Test".utf8) + [UInt8](repeating: 0, count: 37))
    let baseline = try wire.receive(packet(1, initial + idle + model + macro))
    #expect(baseline.profile == nil)
    let connected = try wire.receive(packet(2, command("InCm")))
    #expect(connected.profile?.product == "Test")
    #expect(connected.profile?.macros[1]?.name == "演台")
    #expect(connected.profile?.macros[1]?.eligible == true)
    let changed = try wire.receive(packet(3, command("MPrp", [0,1,1,1,0,0,0,0]) + waiting))
    #expect(changed.profile?.macros[1]?.eligible == false)
    #expect(changed.readings.count == 1)
    let bad = packet(4, command("MPrp", [0,1,1,0,0,1,0,0]))
    #expect(throws: ATEMWire.Failure.malformed) { try wire.receive(bad) }
}
