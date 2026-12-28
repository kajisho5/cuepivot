#if os(macOS)
import SwiftUI

struct CameraBar: View {
    let pocket: Pocket
    let observing: Bool
    @State private var confirm = false
    private var locked: Bool { pocket.busy || pocket.lease != nil }

    private var armHint: String {
        guard let status = pocket.status else { return "接続後に「取得」を押してください。" }
        if !status.enabled { return "実機連動の試験用に起動してください。" }
        if let reason = status.reason { return reason }
        if !observing || !pocket.ready { return "ATEM の接続とアイドルを確認してください。" }
        if pocket.eligible.isEmpty { return "使用可能と確認できたマクロがありません。" }
        if !pocket.canArm { return "使用可能なマクロと同じ番号に画角を登録してください。" }
        return "次の新しいユーザー待機を 1 回だけ受け付けます。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(pocket.simulated ? "仮想 4P" : "Osmo").bold()
                Button("取得") { Task { await pocket.refresh() } }.disabled(locked)
                Menu("設定") {
                    if let data = pocket.controls {
                        Text(pocket.simulated ? "仮想設定・実機へ送信しません" : "機器報告と参考候補を含みます")
                        ForEach(data.groups.keys.sorted(), id: \.self) { title in
                            Menu(title) {
                                let choices = data.groups[title] ?? []
                                ForEach(choices.indices, id: \.self) { row in
                                    Button((choices[row].selected == true ? "✓ " : "") + choices[row].label) { Task { await pocket.change(choices[row]) } }
                                }
                            }
                        }
                    }
                }.fixedSize().disabled(locked || pocket.controls?.groups.isEmpty != false)
                Menu("状態") {
                    if let data = pocket.controls {
                        ForEach(data.info.keys.sorted(), id: \.self) { key in
                            Menu(key) {
                                let lines = data.info[key] ?? []
                                ForEach(lines.indices, id: \.self) { i in Text(lines[i]) }
                            }
                        }
                    }
                    if !pocket.simulated {
                        Divider()
                        Link("詳細ステータスを表示", destination: PocketAPI.home.appendingPathComponent("api/status"))
                        Link("全トピックを表示", destination: PocketAPI.home.appendingPathComponent("api/topics"))
                        Link("設定候補を表示", destination: PocketAPI.home.appendingPathComponent("api/exposure/options"))
                    }
                }.fixedSize()
                if !pocket.simulated {
                    Menu("Osmo Client") {
                        Link("映像・詳細設定・メディア", destination: PocketAPI.home)
                        Divider()
                        Button("初回セットアップ…") { tool("Setup") }
                        Button("接続ツールを起動") { tool("Start") }
                        Button("実機連動の試験用に起動…") { tool("Bench") }
                    }.fixedSize().disabled(locked)
                }
                Spacer()
                ForEach(1...2, id: \.self) { n in
                    Button("0\(n) に登録") { Task { await pocket.capture(n) } }
                        .disabled(locked || pocket.status?.position == nil)
                }
                if pocket.lease != nil {
                    Button("連動を停止") { pocket.stop() }.buttonStyle(.borderedProminent).tint(.red)
                } else if pocket.simulated {
                    Button("仮想連動を有効にする") { Task { await pocket.arm() } }
                        .disabled(!pocket.canArm).buttonStyle(.borderedProminent)
                } else {
                    Button("1 回連動…") { confirm = true }
                        .disabled(!observing || !pocket.canArm).help(armHint)
                }
            }
            HStack {
                if let route = pocket.controls?.info["接続設定"]?.first {
                    Text("設定 · " + route).font(.caption).foregroundStyle(.secondary)
                }
                if pocket.simulated, let info = pocket.controls?.info {
                    Text(["露出", "ISO", "撮影"].compactMap { key in
                        guard let value = info[key]?.first else { return nil }
                        return key == "ISO" ? "ISO " + value : value
                    }.joined(separator: " · ")).font(.caption)
                }
                if !pocket.signal.isEmpty && pocket.signal != pocket.note {
                    Text(pocket.signal).font(.caption).monospacedDigit().lineLimit(1)
                }
                Text(pocket.note).lineLimit(2).foregroundStyle(pocket.lease == nil ? Color.secondary : .orange)
            }
        }
        .padding(12).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .task {
            guard !pocket.simulated else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                await pocket.checkConnection()
            }
        }
        .confirmationDialog("次の専用マクロで実機を動かします", isPresented: $confirm, titleVisibility: .visible) {
            Button("本番出力外・固定・追尾オフを確認して有効化") { Task { await pocket.arm() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            let numbers = pocket.eligible.sorted().filter { pocket.status?.slots[String($0)] != nil }
            Text("対象マクロ " + numbers.map { "0" + String($0) }.joined(separator: "・") +
                 "。4P と ATEM の接続先、マクロ名、可動範囲、登録値を確認し、実機で停止できる状態にしてください。映像は切り替えません。")
        }
    }

    private func tool(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "command") else { return }
        NSWorkspace.shared.open(url)
    }
}
#endif
