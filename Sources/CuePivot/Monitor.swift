import CueCore
import Foundation
import Observation

@MainActor @Observable
final class Monitor {
    private(set) var pocket: Pocket
    private let api: PocketAPI
    private(set) var profile = ATEMProfile()
    private var virtualStart: ContinuousClock.Instant?
    var virtual: Bool { pocket.simulated }
    private let port: UInt16

    init(api: PocketAPI = PocketAPI(), port: UInt16 = 9910) {
        self.api = api
        pocket = Pocket(api: api)
        self.port = port
    }
    var address = ""
    private(set) var trace: Trace?
    private(set) var active = false
    private(set) var status = "未接続"
    private(set) var detail = "通常は観測のみです。実機連動は試験用の 1 回に限ります。"
    private(set) var index: UInt32?
    private(set) var history: [String] = []
    private(set) var demoStep = 0
    private(set) var warning = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation: UInt64 = 0
    private var previous: Reading?
    private var previousVerdict: Verdict?
    static let indices: [UInt32] = [0, 1]

    var canConnect: Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy {
            guard let octet = UInt8($0) else { return false }
            return String(octet) == $0
        } && (1...223).contains(Int(parts[0]) ?? 0)
    }

    func connect() {
        guard canConnect, !active else { return }
        start()
        pocket.setEligible(Device.usesSDK ? [1, 2] : [])
        status = "接続中"
        detail = "ATEM の応答を待っています。"
        let id = generation
        let host = address
        task = Task {
            guard generation == id, !Task.isCancelled else { return }
            do {
                for try await input in Device.events(address: host, port: port) {
                    guard generation == id, !Task.isCancelled else { return }
                    switch input {
                    case .connected(let count):
                        trace = Trace(source: Device.usesSDK ? .device : .udp, capacity: count, allowed: Set(Self.indices))
                    case .profile(let newProfile):
                        updateProfile(newProfile)
                    case .sample(let sample):
                        consume(sample)
                    }
                }
                if generation == id { stop("接続終了") }
            } catch {
                guard generation == id else { return }
                stop(error as? Device.Failure == .connection ? "接続失敗" : "観測中断")
                warning = true
                detail = "接続先とマクロ状態を確認し、手動で再接続してください。"
            }
        }
    }

    func updateProfile(_ newProfile: ATEMProfile) {
        if profile != newProfile, pocket.lease != nil { pocket.stop() }
        profile = newProfile
        let valid = Self.indices.filter { index in
            index < (trace?.capacity ?? 0) && profile.macros[index]?.eligible == true
        }
        pocket.setEligible(Set(valid.map { Int($0 + 1) }))
    }

    func startVirtual() async {
        guard !active, !pocket.busy else { return }
        start()
        virtualStart = .now
        pocket = Pocket(api: VirtualCamera())
        trace = Trace(source: .virtual, capacity: 2, allowed: Set(Self.indices))
        var sample = ATEMProfile()
        sample.product = "仮想 ATEM"
        sample.macros[0] = .init(name: "会場全景", used: true, unsupported: false)
        sample.macros[1] = .init(name: "演台の寄り", used: true, unsupported: false)
        updateProfile(sample)
        simulate(.idle)
        await pocket.refresh()
    }

    func simulate(_ playback: Playback, index: UInt32? = nil) {
        guard virtual, active, let virtualStart, trace?.source == .virtual else { return }
        let elapsed = virtualStart.duration(to: .now).components
        let time = UInt64(elapsed.seconds * 1_000_000 + elapsed.attoseconds / 1_000_000_000_000)
        let reading = Reading(playback, index: index)
        consume(Sample(first: reading, second: reading, readUS: time, notifiedUS: time, signals: 1))
    }

    func advanceDemo() {
        if !active {
            start()
            trace = Trace(source: .demo, capacity: 2, allowed: Set(Self.indices))
        }
        guard trace?.source == .demo, demoStep < Demo.steps.count else { return }
        consume(Demo.sample(demoStep))
        demoStep += 1
    }

    private func start() {
        generation += 1
        trace = nil
        profile = ATEMProfile()
        previous = nil
        previousVerdict = nil
        warning = false
        history.removeAll()
        demoStep = 0
        active = true
    }

    func stop(_ reason: String = "観測終了") {
        generation += 1
        pocket.stop()
        if virtual {
            virtualStart = nil
            pocket = Pocket(api: api)
        }
        profile = ATEMProfile()
        task?.cancel()
        task = nil
        active = false
        index = nil
        status = reason
        detail = "次の観測開始で記録を消去します。必要なら先に CSV を保存してください。"
    }

    private func consume(_ sample: Sample) {
        let reading = sample.first
        guard let verdict = trace?.record(reading, sample.second, at: sample.readUS,
                                          notified: sample.notifiedUS, signals: sample.signals) else { return }
        if trace?.source != .demo {
            if sample.received.duration(to: .now) > .milliseconds(300) {
                pocket.stop()
            } else {
                pocket.observe(verdict, reading: reading)
            }
        }
        // Keep periodic reads in the CSV without flooding the visible history.
        if sample.signals == 0, previous == reading,
           (verdict == previousVerdict || verdict == .duplicate) { return }
        previous = reading
        previousVerdict = verdict
        index = verdict == .unstable ? nil : reading.index
        let number = reading.number.map { String(format: "%02llu", $0) } ?? "—"
        let prefix = "マクロ " + number
        let demo = trace?.source == .demo || virtual
        warning = false
        switch verdict {
        case .ready:
            status = "受付可能"
            detail = demo ? "アイドルを確認しました。次の操作に進めます。" : "ATEM はアイドルです。専用マクロ 01 または 02 を実行してください。"
        case .tracking:
            status = "実行中"
            detail = prefix + " のユーザー待機を待っています。"
        case .detected:
            status = "待機を検出"
            detail = prefix + (demo ? " を 1 回記録しました。" : " を 1 回記録しました。再開・停止は ATEM で行ってください。")
        case .duplicate:
            status = "待機中"
            detail = prefix + " は記録済みです。重複は数えません。"
        case .needsIdle:
            status = "受付保留"
            detail = prefix + (demo ? " はアイドルの前なので数えません。" : " は数えません。ATEM のアイドルを確認してください。")
        case .mismatch, .unsupported, .unstable:
            warning = true
            status = "対象外"
            detail = verdict == .unstable ? "再読結果が一致しません。" :
                (verdict == .mismatch ? "途中で番号が変わりました。" : "割当外、ループ、または記録中です。")
        }
        if virtual {
            if verdict == .ready {
                detail = "「仮想連動を有効にする」を押して、マクロ 01 または 02 を選びます。"
            } else if verdict == .detected {
                detail = "仮想カメラの状態を確認し、「待機を解除」で次の操作に進みます。"
            }
        }
        let time = String(format: "+%.3f s", Double(sample.readUS) / 1_000_000)
        history.insert(time + "    " + status + "    " + detail, at: 0)
        history = Array(history.prefix(4))
    }
}
