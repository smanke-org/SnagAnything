#if DEBUG
import AppKit
import CaptureLensKit
import VisionKit

/// Right-clicks the picture in the library, as a person would, and checks that Copy Image
/// puts the marks on the clipboard. Test copies only (APP_STORE), with a clipboard of its own:
/// `CAPTURELENS_DEBUG_PICTURE_MENU=<report file>`.
@MainActor
enum DebugPictureMenu {
    static func start() {
        guard let path = ProcessInfo.processInfo.environment["CAPTURELENS_DEBUG_PICTURE_MENU"] else { return }
        Task { await run(report: path) }
    }

    private static func run(report path: String) async {
        var lines: [String] = []
        func note(_ what: String, _ ok: Bool) {
            lines.append("\(ok ? "ok  " : "FAIL") \(what)")
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let board = NSPasteboard(name: .init("com.smanke.CaptureLens.menu-test"))
        Clipboard.board = board
        let store = LibraryStore.shared, editor = AnnotationEditor.shared
        editor.showResult = false
        guard let image = page(), let added = store.add(image: image, kind: .region, scale: 1, source: .init(appName: "Check"),
                                                        cursor: nil, analyze: false) else { note("a test picture", false); exit(1) }
        let id = added.id, original = store.pngData(id)
        LibraryWindow.shared.show(select: id)
        guard let window = LibraryWindow.shared.window else { exit(1) }
        await rest(4) // Live Text reads the picture

        /// Right-clicks `point` (in the picture, from its top left), then picks `title`.
        func rightClick(_ point: CGPoint, in view: NSView, pick title: String) async -> [String] {
            var titles: [String] = []
            let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
                guard let menu = note.object as? NSMenu, titles.isEmpty else { return }
                titles = menu.items.map(\.title)
                let index = menu.items.firstIndex { $0.title == title }
                RunLoop.main.add(Timer(timeInterval: 0.3, repeats: false) { _ in
                    menu.cancelTracking()
                    if let index { menu.performActionForItem(at: index) }
                }, forMode: .common)
            }
            let at = view.convert(view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            await rest(1.5)
            NotificationCenter.default.removeObserver(observer)
            return titles
        }
        func check(_ name: String, at point: CGPoint, in view: NSView?) async {
            guard let view else { return note("\(name): no view", false) }
            board.clearContents()
            let titles = await rightClick(point, in: view, pick: "Copy Image")
            let copied = board.data(forType: .png)
            let expected = store.entry(id).flatMap(Flattener.png)
            note("\(name): \(titles.joined(separator: " | "))", copied != nil && copied == expected && copied != original)
        }

        guard let layer = find(AnnotationLayerView.self, in: window.contentView) else { note("the picture", false); exit(1) }
        let mark = Annotation(kind: .rectangle, rect: CGRect(x: 320, y: 220, width: 200, height: 120), style: .standard)
        editor.commit([mark], action: "Add")
        editor.tool = .select
        await rest(0.5)
        await check("select tool, on text", at: CGPoint(x: 90, y: 60), in: layer)
        await check("select tool, on a blank part", at: CGPoint(x: 120, y: 330), in: layer)
        await check("select tool, on the mark's edge", at: CGPoint(x: 320, y: 280), in: layer)
        editor.tool = .draw(.rectangle)
        await rest(0.5)
        await check("drawing tool", at: CGPoint(x: 120, y: 330), in: layer)

        let text = Annotation(kind: .text, rect: CGRect(x: 60, y: 120, width: 300, height: 40), style: .standard)
        editor.commit(editor.annotations + [text], action: "Add")
        await rest(0.3)
        layer.beginTextEditing(text)
        layer.subviews.compactMap { $0 as? NSTextView }.first?.string = "still typing"
        await check("while typing on the picture", at: CGPoint(x: 120, y: 330), in: layer)
        note("the typed text is kept", store.entry(id)?.annotations.last?.text == "still typing")

        editor.showResult = true
        await rest(1)
        await check("finished picture", at: CGPoint(x: 120, y: 330), in: find(CheckerImageView.self, in: window.contentView))
        note("the original is unchanged", store.pngData(id) == original)
        board.releaseGlobally()
        lines.append("done")
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        exit(0)
    }

    private static func find<V: NSView>(_ type: V.Type, in view: NSView?) -> V? {
        guard let view else { return nil }
        if let match = view as? V { return match }
        for child in view.subviews { if let match = find(type, in: child) { return match } }
        return nil
    }

    /// A white page with a line of text at the top.
    private static func page() -> CGImage? {
        let size = CGSize(width: 600, height: 400)
        guard let context = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill()
        CGRect(origin: .zero, size: size).fill()
        ("Quarterly report" as NSString).draw(at: CGPoint(x: 40, y: 320), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
#endif
