import Testing
import Foundation
@testable import CuePivot

@Test @MainActor func demoIsIsolated() throws {
    let model = Monitor()
    for expected in [0, 0, 0, 1, 1, 1, 1, 2] {
        model.advanceDemo()
        #expect(model.trace?.detections == expected)
    }
    if let path = ProcessInfo.processInfo.environment["CUEPIVOT_TRACE"] {
        let trace = try #require(model.trace)
        try trace.csv.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
    }
    #expect(model.trace?.rows.count == 8)
    #expect(model.trace?.source == .demo)
    #expect(model.history.count == 4)
    model.stop()
    #expect(!model.active)
    #expect(model.trace?.detections == 2)
    model.advanceDemo()
    #expect(model.trace?.detections == 0)
    #expect(model.trace?.rows.count == 1)
}

#if os(macOS)
import SwiftUI

@Test @MainActor func renderDemo() throws {
    guard let path = ProcessInfo.processInfo.environment["CUEPIVOT_PREVIEW"] else { return }
    let app = NSApplication.shared
    app.appearance = NSAppearance(named: .darkAqua)
    let model = Monitor()
    for _ in 0..<4 { model.advanceDemo() }
    let url = URL(fileURLWithPath: path)
    try snapshot(ObserverView(monitor: model), to: url)
    let bench = Desk(url: url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString))
    try snapshot(WorkspaceView(monitor: Monitor(), desk: bench, rehearsal: .constant(false)),
                 to: url.deletingLastPathComponent().appendingPathComponent("desk-devices.png"))
    for state in ["edit", "moving", "lost", "arrived", "stop", "timeout"] {
        let desk = Desk(url: url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString))
        if state == "edit" {
            desk.edit()
        } else {
            if state == "lost" { desk.scenario = .disconnect }
            if state == "timeout" { desk.scenario = .stall }
            desk.arm()
            desk.press(number: 2)
            let id = try #require(desk.rig.motion?.id)
            let end: UInt64 = state == "arrived" ? 2800 : (state == "timeout" ? 5100 : 1200)
            for t in stride(from: UInt64(100), through: end, by: 100) { desk.tick(id: id, elapsed: t) }
            if state == "stop" { desk.stop() }
        }
        try snapshot(WorkspaceView(monitor: Monitor(), desk: desk, rehearsal: .constant(true)),
                     to: url.deletingLastPathComponent().appendingPathComponent("desk-\(state).png"))
    }
}

@MainActor private func snapshot(_ content: some View, to url: URL) throws {
    let view = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    #expect(view.fittingSize.width <= 960)
    #expect(view.fittingSize.height <= 660)
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: url)
}
#endif
