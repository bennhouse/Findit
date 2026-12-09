import AppKit
import ScovaCore
import SwiftUI

struct ScovaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Not observed here: the scene and the menus must not rebuild on every model change.
    private let model = AppModel.shared

    var body: some Scene {
        Window("Findit", id: "main") {
            MainView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        .commands { ScovaCommands(model: model) }
    }
}

struct ScovaCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nuova scheda") {
                // With the window closed, ⌘T opens it again; if miniaturized, restores it first.
                if let win = WindowChrome.mainWindow {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                    model.newTab()
                } else {
                    openWindow(id: "main")
                }
            }
            .keyboardShortcut("t")
            Button("Chiudi scheda") { model.closeSelected() }.keyboardShortcut("w")
            Divider()
            Button("Modifica ricerca") { model.focusSearch() }.keyboardShortcut("l")
            Button("Aggiorna ricerca") { model.refreshSelected() }.keyboardShortcut("r")
            Divider()
            Button("Cancella cronologia e cache…") { model.confirmClearData = true }
        }
        CommandGroup(after: .sidebar) {
            Button("Indietro") { model.goBack() }.keyboardShortcut("[", modifiers: .command)
            Button("Avanti") { model.goForward() }.keyboardShortcut("]", modifiers: .command)
            Divider()
            Button("Scheda successiva") { model.selectNeighbour(1) }.keyboardShortcut("]", modifiers: [.command, .option])
            Button("Scheda precedente") { model.selectNeighbour(-1) }.keyboardShortcut("[", modifiers: [.command, .option])
            Menu("Vai alla scheda") {
                Button("Successiva (⌃Tab)") { model.selectNeighbour(1) }.keyboardShortcut(.tab, modifiers: [.control])
                Button("Precedente (⌃⇧Tab)") { model.selectNeighbour(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
                Divider()
                ForEach(1..<10) { i in
                    Button("Scheda \(i)") { i == 9 ? model.selectIndex(Int.max) : model.selectIndex(i - 1) }
                        .keyboardShortcut(KeyEquivalent(Character("\(i)")), modifiers: .command)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { Snapshots.startIfRequested() }
    }

    /// Closing the window keeps the app open: ⌘T opens a new one, ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
