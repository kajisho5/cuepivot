import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation
import CueCore

struct PocketStatus: Decodable, Sendable {
    let session: String
    let enabled, armed, moving: Bool
    let slots: [String: String]
    let position: String?
    let note: String
    let ok: Bool?
    var reason: String?
}

struct CameraChoice: Decodable, Sendable, Equatable {
    let label, path, body: String
    var selected: Bool?
}

struct CameraControls: Decodable, Sendable {
    let groups: [String: [CameraChoice]]
    let info: [String: [String]]
    let source, session: String
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol CameraTransport: Sendable {
    func snapshot() async throws -> PocketStatus
    func menu() async throws -> CameraControls
    func apply(_ choice: CameraChoice, session: String) async throws -> Bool
    func send(_ action: String, session: String, lease: String, number: Int) async throws -> PocketStatus
}

extension CameraTransport {
    func send(_ action: String, session: String, lease: String) async throws -> PocketStatus {
        try await send(action, session: session, lease: lease, number: 0)
    }
}

struct PocketAPI: CameraTransport {
    static let home = URL(string: "http://127.0.0.1:8091/")!
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    let root: URL
    init(root: URL = Self.home) { self.root = root }

    func request<T: Decodable & Sendable>(_ path: String, body: Data? = nil,
                                         session: String = "") async throws -> T {
        var request = URLRequest(url: root.appendingPathComponent(path))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = path == "cue" ? 2 : 6
        request.setValue("1", forHTTPHeaderField: "X-CuePivot")
        request.setValue(session, forHTTPHeaderField: "X-Cue-Session")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (bytes, response) = try await Self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    func snapshot() async throws -> PocketStatus { try await request("cue") }
    func menu() async throws -> CameraControls { try await request("cue/controls") }
    func apply(_ choice: CameraChoice, session: String) async throws -> Bool {
        struct Result: Decodable { let ok: Bool }
        let result: Result = try await request("api/" + choice.path, body: Data(choice.body.utf8), session: session)
        return result.ok
    }

    func send(_ action: String, session: String, lease: String, number: Int) async throws -> PocketStatus {
        let data = try JSONSerialization.data(withJSONObject: [
            "action": action, "session": session, "lease": lease, "number": number
        ])
        return try await request("cue", body: data)
    }
}

@MainActor @Observable
final class Pocket {
    private(set) var status: PocketStatus?
    private(set) var controls: CameraControls?
    private(set) var note = "Osmo Client を起動し、接続後に「取得」を押してください。"
    private(set) var busy = false
    private(set) var lease: String?
    private(set) var triggered = false
    private(set) var ready = false
    private(set) var signal = ""
    @ObservationIgnored private var requestID = 0
    private let api: any CameraTransport
    private(set) var eligible: Set<Int> = [1, 2]
    var simulated: Bool { api is VirtualCamera }

    func setEligible(_ numbers: Set<Int>) {
        if numbers != eligible && lease != nil { stop() }
        eligible = numbers
    }
    @ObservationIgnored private var pulse: Task<Void, Never>?
    @ObservationIgnored private var epoch = 0

    init(api: any CameraTransport = PocketAPI()) { self.api = api }

    var canArm: Bool {
        guard let status else { return false }
        return !busy && ready && status.enabled && status.position != nil
            && eligible.contains(where: { status.slots[String($0)] != nil }) && lease == nil && !status.armed
    }

    // Once the operator has asked for a reading, expire the panel on disconnect.
    // Never adopt a replacement camera or overwrite an operation in progress.
    func checkConnection() async {
        guard !simulated, !busy, lease == nil, let session = status?.session else { return }
        let id = requestID
        let snapshot = try? await api.snapshot()
        guard !Task.isCancelled, id == requestID, !busy, lease == nil, status?.session == session else { return }
        guard let snapshot, snapshot.session == session else {
            controls = nil
            status = nil
            signal = ""
            note = "接続が切れたか、接続先が変わりました。再取得してください。"
            return
        }
        if let oldReason = status?.reason, note == oldReason {
            note = snapshot.reason ?? (snapshot.enabled ? "試験用・連動オフ" : "手動操作")
        }
        status = snapshot
        signal = snapshot.reason ?? snapshot.position ?? ""
    }

    func refresh() async {
        guard !busy, lease == nil else { return }
        requestID += 1
        busy = true
        defer { busy = false }
        do {
            let snapshot: PocketStatus = try await api.snapshot()
            let settings: CameraControls = try await api.menu()
            guard settings.session == snapshot.session else { throw URLError(.cancelled) }
            controls = settings
            status = snapshot
            signal = ""
            if let reason = snapshot.reason {
                note = reason
            } else if let position = snapshot.position {
                note = simulated ? "現在値　" + position : (snapshot.enabled ? "試験用・連動オフ" : "手動操作")
                if !simulated { signal = position }
            } else if settings.groups.isEmpty {
                note = "接続とカメラの撮影状態を確認してください。"
            } else {
                note = "設定を取得しました。画角登録は 4P の通常動画・Follow で試せます。"
            }
        } catch {
            status = nil
            controls = nil
            signal = ""
            note = "Osmo に接続できません。「接続ツールを起動」を確認してください。"
        }
    }

    func change(_ option: CameraChoice) async {
        guard let session = controls?.session, status?.session == session, !busy, lease == nil,
              controls?.groups.values.contains(where: { $0.contains(option) }) == true else { return }
        requestID += 1
        busy = true
        note = "カメラに問い合わせ中"
        do {
            guard try await api.apply(option, session: session) else { throw URLError(.badServerResponse) }
            if !simulated { try await Task.sleep(for: .milliseconds(450)) }
            busy = false
            await refresh()
            guard session == status?.session else { return }
            let observed = controls?.groups.values.joined().first {
                $0.path == option.path && $0.body == option.body
            }
            if observed?.selected == true {
                note = "取得値と一致 · " + option.label
            } else if option.path == "advanced" {
                note = "応答を受信しました。「状態」で確認してください。"
            } else {
                note = "応答あり・反映未確認。再取得してください。"
            }
        } catch {
            signal = ""
            busy = false
            controls = nil
            status = nil
            note = "設定結果は未確認です。再取得してください。"
        }
    }

    func capture(_ number: Int) async {
        guard let session = status?.session, !busy, lease == nil else { return }
        requestID += 1
        busy = true
        defer { busy = false }
        do {
            let result = try await api.send("capture", session: session, lease: "", number: number)
            guard result.session == session else {
                controls = nil
                status = nil
                note = "接続先が変わりました。再取得してください。"
                return
            }
            status = result
            note = result.ok == true ? result.note : "登録できません。最新の角度・倍率が必要です。"
        } catch {
            controls = nil
            status = nil
            signal = ""
            note = "登録結果は未確認です。再取得してください。"
        }
    }

    func arm() async {
        guard canArm, let session = status?.session else { return }
        let id = UUID().uuidString
        signal = ""
        lease = id
        triggered = false
        requestID += 1
        busy = true
        do {
            let reply = try await api.send("arm", session: session, lease: id)
            guard lease == id else { return }
            busy = false
            guard reply.session == session, reply.ok == true, reply.armed, ready else { stop(); return }
            status = reply
            note = "連動中。次の待機を 1 回だけ受け付けます。"
            pulse = Task { [weak self, api] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(180))
                        let reply = try await api.send("pulse", session: session, lease: id)
                        guard let self, self.lease == id else { return }
                        guard reply.session == session else {
                            self.end()
                            self.status = nil
                            self.controls = nil
                            self.note = "接続変更・停止未確認。再取得してください。"
                            return
                        }
                        self.status = reply
                        self.note = reply.note
                        if !reply.armed || reply.ok != true {
                            self.end()
                            return
                        }
                    } catch {
                        if self?.lease == id { self?.stop() }
                        return
                    }
                }
            }
        } catch { if lease == id { stop() } }
    }

    func observe(_ verdict: Verdict, reading: Reading) {
        ready = verdict == .ready
        guard let id = lease, let snapshot = status else { return }
        if busy && !ready { stop(); return }
        switch verdict {
        case .detected:
            guard !triggered, let number = reading.number,
                  eligible.contains(Int(number)), snapshot.slots[String(number)] != nil else { stop(); return }
            triggered = true
            Task { [weak self, api] in
                guard self?.lease == id else { return }
                do {
                    let reply = try await api.send("recall", session: snapshot.session, lease: id, number: Int(number))
                    guard self?.lease == id else { return }
                    if reply.session != snapshot.session || reply.ok != true { self?.stop(); return }
                    self?.status = reply
                    self?.note = reply.note
                } catch { if self?.lease == id { self?.stop() } }
            }
        case .duplicate: break
        case .tracking, .ready: if triggered { stop() }
        default: stop()
        }
    }

    private func end() {
        epoch += 1
        lease = nil
        busy = false
        triggered = false
        pulse?.cancel()
        pulse = nil
    }

    func stop() {
        ready = false
        guard let session = status?.session, let id = lease else { return }
        end()
        let generation = epoch
        let idAtStop = requestID
        note = simulated ? "仮想連動を解除しました。" : "連動解除・停止未確認。実機を確認してください。"
        Task { [weak self, api] in
            let reply = try? await api.send("stop", session: session, lease: id)
            guard let self, self.epoch == generation, self.requestID == idAtStop,
                  self.lease == nil, self.status?.session == session else { return }
            if let reply, reply.session == session {
                self.status = reply
            } else {
                self.controls = nil
                self.status = nil
                self.signal = ""
            }
        }
    }
}
