import Testing
import Foundation
@testable import CuePivot

@Test @MainActor func editAndRun() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let desk = Desk(url: url)
    desk.edit()
    desk.add()
    desk.rows[2].number = "02"
    desk.save()
    #expect(desk.error != nil)
    #expect(desk.editing)
    desk.rows[2].number = "99"
    desk.rows[2].name = "追加画角"
    desk.save()
    #expect(desk.idle)
    let relaunched = Desk(url: url)
    #expect(relaunched.project == desk.project)
    #expect(relaunched.idle)
    relaunched.arm()
    relaunched.edit()
    #expect(!relaunched.editing)
    relaunched.press(number: 99)
    #expect(relaunched.moving)
    let id = try #require(relaunched.rig.motion?.id)
    relaunched.stop()
    relaunched.tick(id: id, elapsed: 4000)
    #expect(relaunched.rig.motion?.state == .stopUnconfirmed)
    #expect(!relaunched.idle)
    relaunched.reset()
    #expect(relaunched.idle)
}

@Test @MainActor func preserveCorruptProject() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try Data([0]).write(to: url)
    let desk = Desk(url: url)
    desk.edit()
    #expect(desk.readOnly && !desk.editing)
    #expect(try Data(contentsOf: url) == Data([0]))
}
