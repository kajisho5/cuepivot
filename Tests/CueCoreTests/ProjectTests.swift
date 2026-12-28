import Foundation
import Testing
import CueCore

@Test func localRoundTripAndConflict() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("rehearsal.json")
    var draft = try Project.load(from: url)
    draft.cues[0].number = 100
    draft.cues[0].name = "上手"
    let saved = try draft.save(to: url)
    #expect(saved.revision == 1)
    #expect(try Project.load(from: url) == saved)
    #expect(throws: Project.Issue.changed) { try draft.save(to: url) }
    var rig = try Rehearsal(project: saved)
    rig.arm()
    rig.press(1, scenario: .normal, at: 1)
    #expect(rig.count == 0)
    rig.press(100, scenario: .normal, at: 2)
    #expect(rig.selected?.name == "上手")
    #expect(rig.count == 1)
}

@Test func preserveDamagedOrNewerFile() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    for raw in ["{", #"{"version":9,"revision":0,"cues":[]}"#] {
        let bytes = Data(raw.utf8)
        try bytes.write(to: url)
        #expect(throws: (any Error).self) { try Project.load(from: url) }
        #expect(throws: (any Error).self) { try Project.example.save(to: url) }
        #expect(try Data(contentsOf: url) == bytes)
    }
}

@Test func rejectInvalidBindings() {
    var draft = Project.example
    draft.cues[0].number = 2
    #expect(throws: Project.Issue.duplicate) { try draft.validate() }
    for n in [0, 101] {
        draft.cues[0].number = n
        #expect(throws: Project.Issue.number) { try draft.validate() }
    }
    draft = .example
    draft.cues[1].name = "  "
    #expect(throws: Project.Issue.name) { try draft.validate() }
    draft = .example
    draft.cues[1].target = Pose(0, 91, 1)
    #expect(throws: Project.Issue.target) { try draft.validate() }
}
