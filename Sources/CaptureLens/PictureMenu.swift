import AppKit
import CaptureLensKit
import VisionKit

/// The right-click menu on the picture itself. Everything in it works on the capture as it
/// looks, marks drawn in, never on the untouched original underneath.
@MainActor
enum PictureMenu {
    /// - Parameter prepare: runs before an action, to keep text still being typed on the picture.
    static func menu(for id: UUID?, prepare: @escaping () -> Void = {}) -> NSMenu? {
        guard let id, LibraryStore.shared.entry(id) != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(copyItem(id, prepare: prepare))
        menu.addItem(ActionMenuItem("Save As…", symbol: nil) {
            prepare()
            if let item = LibraryStore.shared.entry(id) { Exporter.save(item) }
        })
        menu.addItem(shareItem(id, prepare: prepare))
        return menu
    }

    /// Live Text's own menu, with its Copy Image and Share Image replaced: those take the
    /// original, without the marks.
    static func adapt(_ menu: NSMenu, for id: UUID?, prepare: @escaping () -> Void) -> NSMenu {
        guard let id else { return menu }
        replace(ImageAnalysisOverlayView.MenuTag.copyImage, in: menu, with: copyItem(id, prepare: prepare))
        replace(ImageAnalysisOverlayView.MenuTag.shareImage, in: menu, with: shareItem(id, prepare: prepare))
        return menu
    }

    /// Copies the capture as it is now, not as it was when the menu opened.
    static func copy(_ id: UUID) {
        guard let item = LibraryStore.shared.entry(id), let png = Flattener.png(item) else { return }
        Clipboard.copy(png: png)
        ActivityStore.shared.record(ActivityKey.copies)
        Notice.shared.show("Copied")
    }

    private static func copyItem(_ id: UUID, prepare: @escaping () -> Void) -> NSMenuItem {
        let item = ActionMenuItem("Copy Image", symbol: nil) { prepare(); copy(id) }
        item.tag = ImageAnalysisOverlayView.MenuTag.copyImage
        return item
    }

    private static func shareItem(_ id: UUID, prepare: @escaping () -> Void) -> NSMenuItem {
        let item = ActionMenuItem("Share…", symbol: nil) {
            prepare()
            if let item = LibraryStore.shared.entry(id) { ShareButton.shareAtPointer([item]) }
        }
        item.tag = ImageAnalysisOverlayView.MenuTag.shareImage
        return item
    }

    private static func replace(_ tag: Int, in menu: NSMenu, with item: NSMenuItem) {
        let index = menu.indexOfItem(withTag: tag)
        guard index >= 0 else { return }
        menu.removeItem(at: index)
        menu.insertItem(item, at: index)
    }
}
