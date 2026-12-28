#if os(macOS)
import CueCore
import SwiftUI

private extension Rehearsal.Scenario {
    var title: String {
        switch self {
        case .normal: "正常"
        case .silence: "位置情報が停止"
        case .disconnect: "4P 切断"
        case .change: "別マクロに変更"
        case .stall: "目標に届かない"
        }
    }
}

struct RehearsalView: View {
    @Bindable var desk: Desk
    private var motion: Motion? { desk.rig.motion }
    private var accent: Color {
        switch motion?.state {
        case .moving: .cyan
        case .arrived: .mint
        case nil: desk.rig.armed ? .mint : .secondary
        default: .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("マクロ割当").font(.title.bold())
                Text("\(desk.project.cues.count) 件").foregroundStyle(.secondary)
                Spacer()
                Label("シミュレーション　実機への送信なし", systemImage: "desktopcomputer")
                    .foregroundStyle(.mint)
            }
            controls
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(["ATEM 番号", "画角名", "パン (°)", "チルト (°)", "ズーム (×)", "操作"], id: \.self) {
                        Text($0).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .foregroundStyle(.secondary).padding(14)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            if desk.editing {
                                ForEach($desk.rows) { $row in
                                    editRow($row).id(row.id)
                                }
                            } else {
                                ForEach(desk.project.cues) { cue in
                                    displayRow(cue).id(cue.id)
                                }
                            }
                        }
                    }
                    .onChange(of: desk.rows.count) { old, new in
                        if old > 0, new > old, let last = desk.rows.last { proxy.scrollTo(last.id) }
                    }
                }
            }
            .frame(minHeight: 214)
            .background(.white.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            HStack {
                Text("直近の操作").font(.headline)
                Spacer()
                Text("模擬呼び出し　\(desk.rig.count) 回").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                if desk.history.isEmpty { Text("実際の機器を接続せずに動作を試せます。").foregroundStyle(.secondary) }
                ForEach(desk.history.indices, id: \.self) { i in
                    Text(desk.history[i]).foregroundStyle(i == 0 ? Color.primary : .secondary)
                }
            }.frame(minHeight: 72, alignment: .top)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 20) {
                        Text(desk.status).font(.title2.bold()).foregroundStyle(accent)
                        if let selected = desk.rig.selected {
                            Text(selected.name).lineLimit(1).frame(maxWidth: 160, alignment: .leading)
                            if let live = motion?.current {
                                Text(String(format: "現在　%+.1f°　%+.1f°　%.2f×", live.pan, live.tilt, live.zoom))
                                    .monospacedDigit()
                            }
                        }
                    }
                    Text(desk.error ?? desk.detail).foregroundStyle(desk.error == nil ? Color.primary : .orange)
                }
                Spacer()
                action.controlSize(.large)
            }.frame(minHeight: 62)
        }
        .padding(26)
        .frame(minWidth: 920, minHeight: 590)
        .task(id: motion?.id) {
            guard let id = motion?.id, desk.moving else { return }
            let start = ContinuousClock.now
            while desk.moving, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                let (seconds, fraction) = start.duration(to: .now).components
                desk.tick(id: id, elapsed: UInt64(seconds * 1000 + fraction / 1_000_000_000_000_000))
            }
        }
    }

    @ViewBuilder private var controls: some View {
        HStack {
            if desk.editing {
                Button("画角を追加", systemImage: "plus") { desk.add() }.disabled(desk.rows.count >= Project.capacity)
                Spacer()
                Button("キャンセル") { desk.cancel() }
                Button("保存") { desk.save() }.buttonStyle(.borderedProminent)
            } else {
                Picker("試験条件", selection: $desk.scenario) {
                    ForEach(Rehearsal.Scenario.allCases, id: \.self) { s in Text(s.title).tag(s) }
                }.fixedSize().disabled(!desk.idle)
                Spacer()
                Button("割当を編集", systemImage: "pencil") { desk.edit() }.disabled(!desk.idle || desk.readOnly)
            }
        }.controlSize(.large)
    }

    private func displayRow(_ cue: Cue) -> some View {
        let selected = desk.rig.selected?.id == cue.id
        let fields = [String(format: "%02d", cue.number), cue.name,
                      String(cue.target.pan), String(cue.target.tilt), String(cue.target.zoom)]
        return HStack(spacing: 8) {
            ForEach(fields.indices, id: \.self) { j in
                Text(fields[j]).lineLimit(1).help(fields[j]).frame(maxWidth: .infinity, alignment: .leading)
            }
            Group {
                if selected {
                    Text(desk.moving ? "移動中" : "対象").foregroundStyle(accent)
                } else {
                    Button("呼び出す") { desk.press(number: cue.number) }
                        .accessibilityLabel("マクロ \(cue.number) を模擬実行").disabled(!desk.rig.armed)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body.monospacedDigit()).padding(14)
        .foregroundStyle(selected ? accent : Color.primary)
        .background(selected ? accent.opacity(0.13) : .clear)
    }

    private func editRow(_ row: Binding<DraftRow>) -> some View {
        HStack(spacing: 8) {
            TextField("番号", text: row.number)
            TextField("画角名", text: row.name)
            TextField("パン", text: row.pan)
            TextField("チルト", text: row.tilt)
            TextField("ズーム", text: row.zoom)
            Button("削除", role: .destructive) {
                let id = row.wrappedValue.id
                desk.rows.removeAll { $0.id == id }
            }.disabled(desk.rows.count == 1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder).padding(14)
    }

    @ViewBuilder private var action: some View {
        if desk.moving {
            Button("移動を停止", systemImage: "stop.fill") { desk.stop() }
                .buttonStyle(.borderedProminent).tint(.red)
        } else if let motion {
            Button(motion.state == .arrived ? "待機を解除" : "停止を確認してリセット") { desk.reset() }
        } else if desk.rig.armed {
            Button("模擬連動を解除") { desk.stop() }
        } else if !desk.editing {
            Button("模擬連動を有効にする") { desk.arm() }.buttonStyle(.borderedProminent)
        }
    }
}
#endif
