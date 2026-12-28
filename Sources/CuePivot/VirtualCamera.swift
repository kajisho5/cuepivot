import CueCore
import Foundation

/// In-memory peer for the device panel. It has no reference to the HTTP client.
actor VirtualCamera: CameraTransport {
    private let session = UUID().uuidString
    private let time: @Sendable () -> UInt64
    private var slots = [1: Pose(0, 0, 1), 2: Pose(14, -3, 2)]
    private var current = Pose(0, 0, 1)
    private var start = Pose(0, 0, 1)
    private var move: Motion?
    private var lease: String?
    private var note = "仮想連動オフ"
    private var values = ["露出": "自動", "ISO": "100", "ホワイトバランス": "自動",
                          "動画形式": "4K 30 fps", "撮影": "録画停止"]
    private static let choices = [
        "露出": ["自動", "マニュアル"], "ISO": ["100", "200", "400", "800", "1600"],
        "ホワイトバランス": ["自動", "3200 K", "4500 K", "5600 K", "6500 K"],
        "撮影": ["録画開始", "録画停止"], "動画形式": ["4K 30 fps", "4K 60 fps", "1080p 60 fps"],
        "ズーム": ["1", "1.5", "2", "3"], "パン": ["-15", "0", "7", "14", "20"],
        "チルト": ["-5", "-3", "0", "5"]
    ]

    init(time: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds / 1_000_000 }) {
        self.time = time
    }

    private func display(_ pose: Pose) -> String {
        String(format: "%+.1f°  %+.1f°  %.2f×", pose.pan, pose.tilt, pose.zoom)
    }

    private func state(_ ok: Bool? = nil) -> PocketStatus {
        PocketStatus(session: session, enabled: true, armed: lease != nil, moving: move != nil,
                     slots: Dictionary(uniqueKeysWithValues: slots.map { (String($0.key), display($0.value)) }),
                     position: display(current), note: note, ok: ok)
    }

    func snapshot() -> PocketStatus { state() }

    func menu() -> CameraControls {
        var info = values.mapValues { [$0] }
        info["機種"] = ["仮想 Pocket 4P"]
        info["接続設定"] = ["仮想・通信なし"]
        info["現在位置"] = [display(current)]
        var groups: [String: [CameraChoice]] = [:]
        for (key, options) in Self.choices {
            if key == "ISO", values["露出"] != "マニュアル" { continue }
            let suffix = key == "ズーム" ? "×" : (["パン", "チルト"].contains(key) ? "°" : "")
            groups[key] = options.map { option in
                let selected: Bool
                switch key {
                case "パン": selected = Double(option) == current.pan
                case "チルト": selected = Double(option) == current.tilt
                case "ズーム": selected = Double(option) == current.zoom
                default: selected = option == values[key]
                }
                return CameraChoice(label: option + suffix, path: key, body: option, selected: selected)
            }
        }
        return CameraControls(groups: groups, info: info, source: "virtual", session: session)
    }

    func apply(_ choice: CameraChoice, session: String) -> Bool {
        guard session == self.session, lease == nil,
              menu().groups[choice.path]?.contains(choice) == true else { return false }
        switch choice.path {
        case "ズーム": current.zoom = Double(choice.body) ?? current.zoom
        case "パン": current.pan = Double(choice.body) ?? current.pan
        case "チルト": current.tilt = Double(choice.body) ?? current.tilt
        default: values[choice.path] = choice.body
        }
        return true
    }

    func send(_ action: String, session: String, lease: String, number: Int) -> PocketStatus {
        guard session == self.session else { return state(false) }
        switch action {
        case "capture" where self.lease == nil && (1...2).contains(number):
            slots[number] = current
            note = "仮想画角 0\(number) を登録"
        case "arm" where self.lease == nil && !lease.isEmpty:
            self.lease = lease
            note = "仮想マクロ 01 または 02 を押してください。"
        case "stop" where self.lease == lease:
            self.lease = nil
            move = nil
            note = "仮想移動を停止"
        case "recall" where self.lease == lease && move == nil:
            guard let target = slots[number] else { return state(false) }
            start = current
            move = Motion(target: target, at: time())
            note = "仮想移動中"
        case "pulse" where self.lease == lease:
            advance()
        default: return state(false)
        }
        return state(true)
    }

    private func advance() {
        guard var motion = move else { return }
        let now = time()
        let t = min(1, Double(now - motion.started) / 2_000)
        func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * t * t * (3 - 2 * t) }
        let target = motion.target
        current = Pose(lerp(start.pan, target.pan), lerp(start.tilt, target.tilt), lerp(start.zoom, target.zoom))
        motion.receive(id: motion.id, sample: current, measured: now, now: now)
        if motion.state == .moving {
            note = "仮想移動中　" + display(current)
            move = motion
        } else {
            note = motion.state == .arrived ? "仮想到達　" + display(current) : "仮想到達未確認"
            lease = nil
            move = nil
        }
    }
}
