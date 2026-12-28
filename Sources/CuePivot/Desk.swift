import CueCore
import Foundation
import Observation

struct DraftRow: Identifiable {
    let id: UUID
    var number, name, pan, tilt, zoom: String

    init(_ cue: Cue) {
        id = cue.id
        number = String(cue.number)
        name = cue.name
        pan = String(cue.target.pan)
        tilt = String(cue.target.tilt)
        zoom = String(cue.target.zoom)
    }

    func cue() throws -> Cue {
        guard let n = Int(number) else { throw Project.Issue.number }
        guard let p = Double(pan), let t = Double(tilt), let z = Double(zoom) else {
            throw Project.Issue.target
        }
        return Cue(id: id, number: n, name: name.trimmingCharacters(in: .whitespaces),
                   target: Pose(p, t, z))
    }
}

@MainActor @Observable
final class Desk {
    private let url: URL
    private(set) var project: Project
    private(set) var rig: Rehearsal
    private(set) var editing = false
    private(set) var readOnly = false
    private(set) var error: String?
    private(set) var history: [String] = []
    var rows: [DraftRow] = []
    var scenario = Rehearsal.Scenario.normal

    init(url: URL) {
        self.url = url
        let loaded = try? Project.load(from: url)
        let project = loaded ?? .example
        self.project = project
        // Both the load and the static fallback are validated before simulation.
        rig = try! Rehearsal(project: project)
        if loaded == nil {
            readOnly = true
            error = "設定を読めません。元ファイルを保全し、見本を読み取り専用で表示しています。"
        }
    }

    var idle: Bool { !rig.armed && rig.motion == nil && !editing }
    var moving: Bool { rig.motion?.state == .moving }

    func edit() {
        guard idle, !readOnly else { return }
        rows = project.cues.map(DraftRow.init)
        editing = true
    }

    func add() {
        let used = Set(rows.compactMap { Int($0.number) })
        guard editing, let n = (1...Project.capacity).first(where: { !used.contains($0) }) else { return }
        rows.append(DraftRow(Cue(number: n, name: "画角 \(n)", target: Pose(0, 0, 1))))
    }

    func cancel() {
        guard editing else { return }
        rows = []
        error = nil
        editing = false
    }

    func save() {
        guard editing, !readOnly else { return }
        do {
            var draft = project
            draft.cues = try rows.map { try $0.cue() }.sorted { $0.number < $1.number }
            let next = try Rehearsal(project: draft)
            project = try draft.save(to: url)
            rig = next
            cancel()
            history = ["割当を保存しました。模擬連動はオフです。"]
        } catch Project.Issue.number {
            error = "番号は 1〜100 の整数で入力してください。"
        } catch Project.Issue.name {
            error = "画角名は改行を入れずに 1〜24 文字で入力してください。"
        } catch Project.Issue.duplicate {
            error = "同じマクロ番号に複数の画角は割り当てられません。"
        } catch Project.Issue.target {
            error = "パン ±180°、チルト ±90°、ズーム 1〜12 倍の数値を入力してください。"
        } catch {
            self.error = "保存できません。元の設定は変更していません。保存先とファイルの版を確認してください。"
        }
    }

    func arm() {
        guard idle else { return }
        rig.arm()
        log("模擬 ATEM のアイドルを確認。1 回の呼び出しを受け付けます。")
    }

    func press(number: Int) {
        guard rig.armed else { return }
        rig.press(number, scenario: scenario, at: 0)
        guard let cue = rig.selected else { return }
        log("マクロ \(cue.number) が待機　／　\(cue.name) を呼び出し")
    }

    func tick(id: UUID, elapsed: UInt64) {
        guard moving, rig.motion?.id == id else { return }
        rig.step(id: id, at: elapsed)
        if !moving { log(status) }
    }

    func stop() {
        guard moving || rig.armed else { return }
        let wasMoving = moving
        rig.stop()
        log(wasMoving ? "停止を要求　／　停止未確認" : "模擬連動を解除")
    }

    func reset() {
        guard !moving, rig.motion != nil else { return }
        rig.acknowledge()
        log("模擬 ATEM の待機を解除。再送はありません。")
    }

    private func log(_ event: String) {
        history.insert(event, at: 0)
        history = Array(history.prefix(3))
    }

    var status: String {
        if editing { return "割当を編集中" }
        switch rig.motion?.state {
        case .moving: return "移動中"
        case .arrived: return "到達"
        case .unconfirmed: return "到達未確認"
        case .disconnected: return "4P 切断・停止未確認"
        case .stopUnconfirmed: return "停止未確認"
        case .interrupted: return "番号変更・停止未確認"
        case nil: return rig.armed ? "受付可能" : "模擬連動オフ"
        }
    }

    var detail: String {
        if editing { return "模擬範囲　パン ±180°　チルト ±90°　ズーム 1〜12 倍" }
        switch rig.motion?.state {
        case .moving: return "模擬 ATEM は待機中です。構図が安定するまでお待ちください。"
        case .arrived: return "目標範囲で安定しました。構図を確認してから手動で待機を解除します。"
        case .unconfirmed: return "位置情報が不足したか、期限を超えました。停止も未確認です。"
        case .disconnected, .stopUnconfirmed, .interrupted:
            return "連動を解除しました。停止を確認する手順を練習してください。"
        case nil: return rig.armed ? "試す画角の「呼び出す」を押してください。" : "模擬連動を有効にしてから、マクロを 1 回試せます。"
        }
    }
}
