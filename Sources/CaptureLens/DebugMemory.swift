#if DEBUG
import AppKit
import CaptureLensKit
import Darwin

/// Measures what the library costs in memory. In an agent CLI test copy (`APP_STORE=<folder>`),
/// `CAPTURELENS_DEBUG_MEMORY=<report>` fills the library with made-up pictures, opens it, scrolls
/// through it, shows some pictures, closes it and opens it again, writing the memory in use at
/// each point, then quits. With `CAPTURELENS_DEBUG_MEMORY_CHECK=1` it checks instead that closing
/// and reopening the library loses nothing.
@MainActor
enum DebugMemory {
    static func start() {
        guard let path = ProcessInfo.processInfo.environment["CAPTURELENS_DEBUG_MEMORY"] else { return }
        if ProcessInfo.processInfo.environment["CAPTURELENS_DEBUG_MEMORY_CHECK"] == "1" {
            Task { await check(report: path) }
        } else if ProcessInfo.processInfo.environment["CAPTURELENS_DEBUG_MEMORY_CHECK"] == "close" {
            Task { await closeCheck(report: path) }
        } else {
            Task { await run(report: path) }
        }
    }

    private static func run(report path: String) async {
        var lines: [String] = []
        func note(_ step: String) {
            let use = footprint()
            lines.append("\(step): \(use.now) MB (peak \(use.peak) MB)")
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

        let store = LibraryStore.shared
        let library = LibraryWindow.shared
        if store.items.count < 300 {
            for n in store.items.count..<300 {
                autoreleasepool {
                    if let image = picture(n) {
                        _ = store.add(image: image, kind: .region, scale: 2, source: .init(appName: "Memory Test"), cursor: nil,
                                      analyze: false)
                    }
                }
            }
            lines.append("filled the library; run again to measure")
            note("filled")
            exit(0)
        }
        await rest(3)
        note("launched, library never opened")
        weak var firstWindow: NSWindow?
        weak var firstContent: NSViewController?
        let hold = ProcessInfo.processInfo.environment["CAPTURELENS_DEBUG_MEMORY_HOLD"] == "1"
        for round in 1...(hold ? 1 : 2) {
            library.show()
            if round == 1 { firstWindow = library.window; firstContent = library.window?.contentViewController }
            await rest(3)
            note("round \(round), library open")
            await scrollThrough(library.window)
            note("round \(round), scrolled through")
            snapshot(library.window, to: path + ".\(round).png")
            for item in store.items.prefix(12) {
                library.state.selection = [item.id]
                await rest(0.6)
            }
            note("round \(round), 12 pictures shown")
            for item in store.items.dropFirst(12).prefix(24) {
                library.state.selection = [item.id]
                await rest(0.4)
            }
            note("round \(round), 36 pictures shown")
            await rest(4)
            note("round \(round), at rest")
            library.window?.close()
            await rest(14)
            note("round \(round), closed for 14 s")
        }
        lines.append("first window gone: \(firstWindow == nil), its views gone: \(firstContent == nil)")
        note("done")
        // Stays up for `footprint` and `leaks` to look at.
        if hold { await rest(60) }
        exit(0)
    }

    /// Opens the library, waits for it to be closed from outside (its close button), and then
    /// sees that it was let go without macOS raising an exception on the way.
    private static func closeCheck(report path: String) async {
        var lines: [String] = []
        func note(_ what: String) {
            lines.append(what)
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        let store = LibraryStore.shared
        while store.items.count < 40, let image = picture(store.items.count) {
            _ = store.add(image: image, kind: .region, scale: 2, source: .init(appName: "Check"), cursor: nil, analyze: false)
        }
        let library = LibraryWindow.shared
        for round in 1...2 {
            library.show()
            weak var window = library.window
            try? await Task.sleep(for: .seconds(4))
            // Something else (an accessibility client, say) can still hold the toolbar's items as
            // the contents go; 1.4.2 raised an exception around then, and crashed a little later.
            let held = library.window?.toolbar?.items ?? []
            defer { withExtendedLifetime(held) {} }
            note("holding \(held.count) toolbar items")
            note("open \(round), sidebar \(LibraryLayout.sidebarWidth)")
            while window?.isVisible == true { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(13))
            note("\(library.state.unloaded && DebugShots.find(library.window?.contentView) == nil ? "ok  " : "FAIL") closed \(round), contents let go")
        }
        exit(0)
    }

    private static func check(report path: String) async {
        var lines: [String] = []
        func note(_ what: String, _ ok: Bool) {
            lines.append("\(ok ? "ok  " : "FAIL") \(what)")
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let store = LibraryStore.shared
        let library = LibraryWindow.shared
        if store.items.isEmpty, let image = picture(0) {
            _ = store.add(image: image, kind: .region, scale: 2, source: .init(appName: "Check"), cursor: nil, analyze: false)
        }
        guard let id = store.items.first?.id else { note("a capture to test with", false); exit(1) }

        library.show(select: id)
        await rest(2)
        library.window?.setFrame(NSRect(x: 140, y: 160, width: 1010, height: 690), display: true)
        await rest(0.5)
        let frame = library.window?.frame

        // Text half typed on the picture when the window closes.
        let mark = Annotation(kind: .text, rect: CGRect(x: 60, y: 60, width: 300, height: 40), style: .standard)
        AnnotationEditor.shared.commit([mark], action: "Add")
        await rest(0.5)
        if let layer = DebugShots.find(library.window?.contentView) {
            layer.beginTextEditing(mark)
            layer.subviews.compactMap { $0 as? NSTextView }.first?.string = "half typed"
        }
        weak var first = library.window
        library.window?.close()
        await rest(1)
        note("half-typed text is kept", store.entry(id)?.annotations.first?.text == "half typed")

        await rest(2)
        library.show()
        note("a quick reopen finds the same window", first != nil && library.window === first)
        await rest(12)
        note("an open window is never released", !library.state.unloaded && library.window?.isVisible == true)

        library.stepAside()
        await rest(13)
        note("hidden for a capture, it is released", library.state.unloaded && DebugShots.find(library.window?.contentView) == nil)
        library.show()
        await rest(2)
        note("reopened with the same frame", library.window?.frame == frame)
        note("reopened with the same capture selected", library.state.selection == [id])
        note("reopened with the picture showing", DebugShots.find(library.window?.contentView)?.baseImage != nil)
        snapshot(library.window, to: path + ".check.png")

        // The pop-out editor outlives the library, and closing it needs no library window.
        EditorWindow.shared.open()
        await rest(1)
        library.window?.close()
        await rest(13)
        note("the pop-out keeps its picture after the library goes",
             library.state.unloaded && DebugShots.find(EditorWindow.shared.debugWindow?.contentView)?.baseImage != nil)
        EditorWindow.shared.close()
        await rest(1)
        note("closing the pop-out works without the library", !EditorWindow.shared.isOpen)
        exit(0)
    }

    private static func scrollThrough(_ window: NSWindow?) async {
        func scrolls(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrolls(in: $0) }
        }
        let all = scrolls(in: window?.contentView)
        guard let grid = all.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
              let document = grid.documentView else { return }
        var y = 0.0
        while y < document.frame.height {
            grid.contentView.scroll(to: CGPoint(x: 0, y: y))
            grid.reflectScrolledClipView(grid.contentView)
            y += grid.contentView.bounds.height * 0.7
            try? await Task.sleep(for: .milliseconds(150))
        }
        // Back to the top: the first pictures were let go and have to show again.
        grid.contentView.scroll(to: .zero)
        grid.reflectScrolledClipView(grid.contentView)
        try? await Task.sleep(for: .seconds(1))
    }

    /// The window as drawn, to see that pictures come back after scrolling away.
    private static func snapshot(_ window: NSWindow?, to path: String) {
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func picture(_ n: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: 2560, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<120 {
            context.setFillColor(CGColor(srgbRed: .random(in: 0...1, using: &random), green: .random(in: 0...1, using: &random),
                                         blue: .random(in: 0...1, using: &random), alpha: 1))
            context.fill(CGRect(x: .random(in: 0...2400, using: &random), y: .random(in: 0...1500, using: &random),
                                width: .random(in: 40...700, using: &random), height: .random(in: 20...400, using: &random)))
        }
        return context.makeImage()
    }

    private static func footprint() -> (now: Int, peak: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Int(info.phys_footprint) / 1_048_576, Int(info.ledger_phys_footprint_peak) / 1_048_576)
    }
}
#endif
