import Testing
@testable import CuePivot

@Test @MainActor func demoIsIsolated() {
    let model = Monitor()
    for expected in [0, 0, 0, 1, 1, 1, 1, 2] {
        model.advanceDemo()
        #expect(model.trace?.detections == expected)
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
import Foundation

@Test @MainActor func renderDemo() throws {
    guard let path = ProcessInfo.processInfo.environment["CUEPIVOT_PREVIEW"] else { return }
    let app = NSApplication.shared
    app.appearance = NSAppearance(named: .darkAqua)
    let model = Monitor()
    for _ in 0..<4 { model.advanceDemo() }
    let view = NSHostingView(rootView: ObserverView(monitor: model))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 630),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    #expect(view.fittingSize.width <= 960)
    #expect(view.fittingSize.height <= 630)
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: path))
}
#endif
