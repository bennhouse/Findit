import AppKit
import SwiftUI

/// The window has no title bar: the tab strip takes its place. AppKit keeps the traffic lights
/// at the top of a 28 pt bar, so they are moved down to sit centred in the taller strip, and put
/// back after every resize or full-screen change (AppKit lays them out again each time).
enum WindowChrome {
    static let stripHeight: CGFloat = 40
    /// The tab sheets start 6 pt down, so their middle is 3 pt below the traffic lights' (at half
    /// the strip): a tab's symbol, title and x, and the "+", are raised by this to line up with them.
    static let contentLift: CGFloat = 3
    /// Space the traffic lights take at the left of the strip.
    static let lightsWidth: CGFloat = 94
    /// Left inset of the tabs in full screen, where the traffic lights are hidden.
    static let fullScreenInset: CGFloat = 14

    @MainActor
    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "main" && ($0.isVisible || $0.isMiniaturized) }
    }

    /// Windows already set up: SwiftUI reuses the same NSWindow when it opens it again.
    @MainActor private static var configured = Set<ObjectIdentifier>()
    @MainActor private static var observers: [ObjectIdentifier: [NSObjectProtocol]] = [:]

    @MainActor
    static func configure(_ window: NSWindow) {
        freeCloseShortcut()
        let key = ObjectIdentifier(window)
        guard configured.insert(key).inserted else {
            placeLights(window)
            return
        }
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.backgroundColor = .windowBackgroundColor
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 640, height: 420)
        placeLights(window)
        let center = NotificationCenter.default
        var tokens: [NSObjectProtocol] = []
        tokens.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { withAnimation(Motion.standard) { AppModel.shared.fullScreen = true } }
        })
        tokens.append(center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { withAnimation(Motion.standard) { AppModel.shared.fullScreen = false } }
        })
        tokens.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                if let old = observers.removeValue(forKey: key) {
                    old.forEach(center.removeObserver)
                }
                configured.remove(key)
                AppModel.shared.windowClosed()
            }
        })
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                     NSWindow.didExitFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                     NSWindow.didBecomeKeyNotification] {
            tokens.append(center.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    if let window { placeLights(window) }
                }
            })
        }
        observers[key] = tokens
    }

    /// AppKit's own File > Close also answers ⌘W; the shortcut belongs to "Chiudi scheda", which
    /// closes the window itself when it is the last tab.
    @MainActor
    static func freeCloseShortcut() {
        for top in NSApp.mainMenu?.items ?? [] {
            for item in top.submenu?.items ?? [] where item.action == #selector(NSWindow.performClose(_:)) {
                item.keyEquivalent = ""
            }
        }
    }

    /// Centres the three buttons vertically in the strip.
    @MainActor
    static func placeLights(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (i, kind) in kinds.enumerated() {
            guard let button = window.standardWindowButton(kind), let bar = button.superview else { continue }
            let size = button.frame.size
            // Bar coordinates start at the bottom; the bar is as tall as AppKit's title bar.
            let centreFromTop = stripHeight / 2
            let y = bar.frame.height - centreFromTop - size.height / 2
            let x = 14 + CGFloat(i) * 20
            if abs(button.frame.origin.y - y) > 0.5 || abs(button.frame.origin.x - x) > 0.5 {
                button.setFrameOrigin(NSPoint(x: x, y: y))
            }
        }
    }

    /// Double-click on the empty strip: what the user set in System Settings (zoom by default).
    @MainActor
    static func doubleClick() {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
        switch action {
        case "Minimize": w.performMiniaturize(nil)
        case "None": break
        default: w.performZoom(nil)
        }
    }
}

/// Gets hold of the hosting NSWindow once the view is in it.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
