#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import CueCore

@main
struct CuePivotApp: App {
    @State private var monitor = Monitor()
    @State private var desk = Desk(url: URL.applicationSupportDirectory.appendingPathComponent("CuePivot/rehearsal.json"))
    @State private var rehearsal = true

    var body: some Scene {
        Window("CuePivot", id: "observer") {
            WorkspaceView(monitor: monitor, desk: desk, rehearsal: $rehearsal)
                .preferredColorScheme(.dark)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    desk.stop()
                    monitor.stop()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                    desk.stop()
                    if monitor.active { monitor.stop("スリープで観測終了") }
                }
                .onDisappear { desk.stop(); monitor.stop() }
        }
        .windowResizability(.contentMinSize)
    }
}

struct WorkspaceView: View {
    let monitor: Monitor
    let desk: Desk
    @Binding var rehearsal: Bool

    var body: some View {
        VStack(spacing: 0) {
            Picker("モード", selection: $rehearsal) {
                Text("リハーサル").tag(true)
                Text("ATEM・Osmo").tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 300)
            .padding(.top, 14).disabled(!desk.idle || monitor.active || monitor.pocket.busy)
            if rehearsal { RehearsalView(desk: desk) }
            else { ObserverView(monitor: monitor) }
        }
        .background(Color(red: 0.09, green: 0.11, blue: 0.15))
    }
}

struct ObserverView: View {
    @Bindable var monitor: Monitor
    @State private var saveFailed = false
    private var demo: Bool { monitor.active && monitor.trace?.source == .demo }

    private func cameraRow(_ index: UInt32) -> [String] {
        if let slot = monitor.pocket.status?.slots[String(index + 1)] {
            let fields = slot.split(separator: " ").map(String.init)
            if fields.count == 3 { return ["登録済み"] + fields }
        }
        return ["未登録", "—", "—", "—"]
    }

    private func macroName(_ index: UInt32) -> String {
        guard let macro = monitor.profile.macros[index] else {
            return monitor.trace?.source == .udp && monitor.active ? "情報なし" : "—"
        }
        if !macro.used { return "空き" }
        if macro.unsupported { return "未対応操作あり" }
        return macro.name.isEmpty ? "名称なし" : macro.name
    }

    @ViewBuilder private var virtualButtons: some View {
        Text("仮想機材").bold().foregroundStyle(.orange)
        ForEach(Monitor.indices, id: \.self) { index in
            Button("マクロ 0\(index + 1)") { monitor.simulate(.waiting, index: index) }
                .disabled(monitor.index != nil || monitor.pocket.busy)
        }
        Button("待機を解除") { monitor.simulate(.idle) }
            .disabled(monitor.index == nil && monitor.pocket.ready)
        Spacer()
        Button("仮想機材を終了") { monitor.stop("仮想機材を終了") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("マクロ割当").font(.title.bold())
                Spacer()
                if let product = monitor.profile.product {
                    Text(product).lineLimit(1).foregroundStyle(.secondary)
                }
                if let trace = monitor.trace, monitor.active && !demo {
                    Text("マクロ枠 \(trace.capacity)").foregroundStyle(.secondary)
                }
                Label(monitor.pocket.lease == nil ? "連動オフ" : (monitor.virtual ? "仮想連動中" : "実機連動中"), systemImage: "eye")
                Divider().frame(height: 15)
                Text(monitor.virtual ? "通信なし" : (demo ? "デモ記録" : (Device.usesSDK ? "ATEM SDK" : "ATEM UDP")))
                    .foregroundStyle(demo || monitor.virtual ? Color.orange : .secondary)
            }
            HStack {
                if monitor.virtual {
                    virtualButtons
                } else if !demo {
                    TextField("ATEM の IPv4 アドレス", text: $monitor.address)
                        .frame(width: 210).disabled(monitor.active)
                    Button("接続") { monitor.connect() }.disabled(!monitor.canConnect || monitor.active)
                } else {
                    Text("デモ版では ATEM に接続しません。").foregroundStyle(.secondary)
                }
                Spacer()
                if !monitor.active {
                    Button("仮想機材で試す") { Task { await monitor.startVirtual() } }
                        .buttonStyle(.borderedProminent).disabled(monitor.pocket.busy)
                    Button("デモを開始") { monitor.advanceDemo() }.disabled(monitor.pocket.busy)
                } else if demo {
                    Button(monitor.demoStep == Demo.steps.count ? "デモ完了" : "次の操作  \(monitor.demoStep) / \(Demo.steps.count)") { monitor.advanceDemo() }
                        .disabled(monitor.demoStep == Demo.steps.count)
                }
                Button("CSV を保存") { save() }.disabled(monitor.trace?.rows.isEmpty != false || monitor.pocket.lease != nil)
            }
            .controlSize(.large)

            if !demo {
                CameraBar(pocket: monitor.pocket, observing: monitor.active).id(monitor.virtual)
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(["ATEM 番号", demo ? "画角名（仮）" : "マクロ名", "パン", "チルト", "ズーム", "状態"], id: \.self) {
                        Text($0).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                }.foregroundStyle(.secondary)
                ForEach(Monitor.indices, id: \.self) { i in
                    let selected = monitor.index == i
                    let values = demo ? (i == 0 ? ["会場全景", "0.0°", "0.0°", "1.0×"] :
                        ["演台の寄り", "+14.0°", "−3.0°", "2.0×"]) : cameraRow(i)
                    let number = Reading(.waiting, index: i).number ?? 0
                    HStack(spacing: 0) {
                        let row = demo ? values : [macroName(i)] + Array(values.dropFirst())
                        let state = selected ? "観測中" : (demo ? "—" : values[0])
                        let fields = [String(format: "%02llu", number)] + row + [state]
                        ForEach(fields.indices, id: \.self) { j in
                            Text(fields[j]).lineLimit(1).help(fields[j]).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                    }
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(selected ? Color.cyan : .primary)
                    .background(selected ? Color.blue.opacity(0.18) : Color.clear)
                }
            }
            .background(.white.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack {
                Text("直近の操作").font(.headline)
                Spacer()
                if let trace = monitor.trace {
                    Text("検出 \(trace.detections) 回   /   記録 \(trace.rows.count) 件   /   省略 \(trace.omitted) 件")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                if monitor.history.isEmpty { Text("観測を開始するとここに表示されます。") }
                ForEach(monitor.history.indices, id: \.self) { i in
                    Text(monitor.history[i]).monospacedDigit().foregroundStyle(i == 0 ? Color.primary : .secondary)
                }
            }.frame(minHeight: 90, alignment: .top)
            Spacer(minLength: 0)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(monitor.status).font(.title2.bold()).foregroundStyle(monitor.warning ? Color.orange : .mint)
                    Text(monitor.detail).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(monitor.virtual ? "仮想移動を停止" : (monitor.pocket.lease == nil ? "観測を終了" : "移動・観測を停止"), systemImage: "stop.fill") {
                    if monitor.virtual { monitor.pocket.stop() } else { monitor.stop() }
                }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).disabled(!monitor.active || (monitor.virtual && monitor.pocket.lease == nil))
            }
        }
        .padding(26)
        .frame(minWidth: 920, minHeight: 590)
        .background(Color(red: 0.09, green: 0.11, blue: 0.15))
        .alert("CSV を保存できませんでした", isPresented: $saveFailed) { Button("閉じる") {} }
    }

    private func save() {
        guard let trace = monitor.trace else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "CuePivot-\(trace.source.rawValue).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try trace.csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { saveFailed = true }
    }
}
#else
@main struct Unsupported {
    static func main() { print("CuePivot requires macOS.") }
}
#endif
