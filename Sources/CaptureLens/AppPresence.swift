import AppKit

/// Where the app shows itself: a Dock icon, a menu bar icon, both, or neither.
///
/// SnagAnything is a menu bar app, so the menu bar icon is on and the Dock icon off
/// by default. Right-clicking the Dock icon offers the settings window (macOS only
/// shows an app's own Dock-menu items while it is running with a Dock icon). With
/// both off the app runs with no icon at all; opening it again from Applications
/// or Spotlight brings up its settings.
@MainActor
enum AppPresence {
    /// Posted when `showInMenuBar` changes, for the status item to follow.
    static let menuBarDidChange = Notification.Name("AppPresence.menuBarDidChange")

    private enum Key {
        static let dock = "showInDock"
        static let menuBar = "showInMenuBar"
    }

    static var showInDock: Bool {
        get { AppDefaults.store.bool(forKey: Key.dock) }
        set {
            guard newValue != showInDock || AppDefaults.store.object(forKey: Key.dock) == nil else { return }
            AppDefaults.store.set(newValue, forKey: Key.dock)
            SettingsSync.shared.localDidChange()
        }
    }

    static var showInMenuBar: Bool {
        get { AppDefaults.store.object(forKey: Key.menuBar) as? Bool ?? true }
        set {
            guard newValue != showInMenuBar || AppDefaults.store.object(forKey: Key.menuBar) == nil else { return }
            AppDefaults.store.set(newValue, forKey: Key.menuBar)
            NotificationCenter.default.post(name: menuBarDidChange, object: nil)
            SettingsSync.shared.localDidChange()
        }
    }

    /// Shown under the two checkboxes while both are off.
    static func hiddenEverywhereNote(appName: String, settingsName: String) -> String {
        "\(appName) will keep running with no icon. To get back here, open it again from Applications or Spotlight; that opens \(settingsName)."
    }

    /// Sets the activation policy to match `showInDock`. With the Dock off, the app still has
    /// its Dock icon while one of its windows is open: macOS gives an app without one no menu
    /// bar, so the window would come up with no menus at the top of the screen. `keepInFront`
    /// is a window to keep visible if the Dock icon does go away, since leaving the Dock
    /// deactivates the app.
    static func applyDock(keepInFront window: NSWindow? = nil) {
        if showInDock {
            inDockForWindow = false
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        } else if hasOpenWindow {
            inDockForWindow = true
            willShowWindow()
        } else {
            // Going back to .accessory while the app is active doesn't take if
            // done synchronously; a runloop turn later it does.
            DispatchQueue.main.async {
                guard !showInDock else { return }
                // A window may have opened since (at launch, the main one does).
                guard !hasOpenWindow else { inDockForWindow = true; return willShowWindow() }
                inDockForWindow = false
                NSApp.setActivationPolicy(.accessory)
                guard let window, window.isVisible else { return }
                // macOS refuses a plain activate once the app has left the Dock.
                window.orderFrontRegardless()
                NSApp.activate(ignoringOtherApps: true)
                window.makeKey()
            }
        }
    }

    /// Shown under "Show in Dock" while it's off.
    static let dockNote = "The Dock icon still shows while a window is open, because macOS only gives an app its menus at the top of the screen along with a Dock icon."

    /// True while the app is in the Dock only because a window is open, so nothing else that
    /// puts it there for a moment (a dialog, say) is cut short.
    private static var inDockForWindow = false

    /// Call before activating the app to show a window, so its menus come up with it.
    static func willShowWindow() {
        // macOS puts some apps in the Dock itself when they're opened again while running, so
        // an app that's already there with "Show in Dock" off counts too.
        let policy = NSApp.activationPolicy()
        guard policy == .accessory || (policy == .regular && !showInDock && !inDockForWindow) else { return }
        inDockForWindow = true
        if policy == .accessory { NSApp.setActivationPolicy(.regular) }
        // Give the window a moment to come up in front.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { takeMenuBar() }
    }

    /// True while the app steps aside for a moment in `takeMenuBar`, so nothing takes that
    /// for the person switching to another app.
    private(set) static var isTakingMenuBar = false

    /// An app that was already in front when it joined the Dock (opened from Finder or
    /// Spotlight while running, say) doesn't get the menu bar: the last app's menus stay up
    /// until the person switches away and back. Going by way of the Dock does that for them.
    private static func takeMenuBar(tries: Int = 8) {
        let dockID = "com.apple.dock"
        guard !isTakingMenuBar, NSApp.activationPolicy() == .regular, NSApp.modalWindow == nil,
              !NSRunningApplication.current.ownsMenuBar else { return }
        guard NSApp.isActive, let window = NSApp.keyWindow else {
            // Still on its way up.
            if tries > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { takeMenuBar(tries: tries - 1) } }
            return
        }
        guard !(window is NSPanel),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: dockID).first else { return }
        isTakingMenuBar = true
        dock.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            // Not if the person has gone to another app meanwhile.
            let front = NSWorkspace.shared.frontmostApplication
            if front == nil || front == .current || front?.bundleIdentifier == dockID, window.isVisible {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { isTakingMenuBar = false }
        }
    }

    /// Follows windows opening and closing. Call once at launch.
    static func followWindows() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if hasOpenWindow { willShowWindow() } }
        }
        center.addObserver(forName: NSApplication.willHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { hidWindows = hasOpenWindow }
        }
        center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard closeOnceShown else { return }
                closeOnceShown = false
                _ = closeWindows()
            }
        }
        // Losing the keyboard covers windows that are ordered out rather than closed.
        for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification, NSApplication.didUnhideNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { leaveDockIfNoWindows() }
            }
        }
    }

    /// Takes the Dock icon away again once the last window has closed. A moment later, so
    /// going from one window to the next doesn't make it blink; and not while a panel has the
    /// keyboard, which leaving the Dock would take from it.
    private static func leaveDockIfNoWindows() {
        guard inDockForWindow else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard inDockForWindow, !isTakingMenuBar, !showInDock, !hasOpenWindow, !NSApp.isHidden,
                  NSApp.modalWindow == nil, NSApp.keyWindow == nil else { return }
            inDockForWindow = false
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// A real window is open, or minimized; dialogs and floating panels don't count.
    private static var hasOpenWindow: Bool {
        NSApp.windows.contains(where: isOpenWindow)
    }

    private static func isOpenWindow(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) && !(window is NSPanel) && (window.isVisible || window.isMiniaturized)
    }

    /// The app was hidden (⌘H) with a window open.
    private static var hidWindows = false
    /// Quit while hidden: the windows close as soon as they're back.
    private static var closeOnceShown = false

    /// Closes every open window, as their close buttons do, and says whether there were any.
    /// Panels (the capture bar, a recording's controls) stay.
    static func closeWindows() -> Bool {
        guard NSApp.modalWindow == nil else { return false }
        // A hidden app's windows can't be closed until they're back, a moment after it's shown.
        if NSApp.isHidden, hidWindows {
            closeOnceShown = true
            NSApp.unhideWithoutActivation()
            return true
        }
        guard hasOpenWindow else { return false }
        // First, since closing it brings the library back up.
        EditorWindow.shared.close()
        for window in NSApp.windows where isOpenWindow(window) && window.attachedSheet == nil { window.close() }
        return true
    }

    /// The Dock icon's right-click menu: one item that opens the settings window.
    static func dockMenu(title: String, target: AnyObject, action: Selector) -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        menu.addItem(item)
        return menu
    }

    /// A standard app menu for while the app has a Dock icon (and so a menu
    /// bar of its own): About, settings on ⌘,, Hide and Quit.
    static func mainMenu(appName: String, settingsTitle: String, target: AnyObject, settings: Selector) -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        // Through the app delegate's showAbout, so the panel carries the beta label.
        appMenu.addItem(withTitle: "About \(appName)", action: NSSelectorFromString("showAbout"), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = NSMenuItem(title: settingsTitle, action: settings, keyEquivalent: ",")
        prefs.target = target
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu
        return main
    }
}
