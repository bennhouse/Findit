import ScovaCore
import SwiftUI

struct MainView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(model: model)
                // The popup dims the whole window, the tab strip too; a click here closes it.
                .overlay {
                    if let tab = model.selected, tab.popup != nil {
                        DimLayer { withAnimation(Motion.standard) { tab.popup = nil } }
                            .transition(.opacity)
                    }
                }
            ZStack {
                // Every tab stays alive (scroll position, running search); only the selected
                // one is visible. Switching cuts cleanly with no cross-fade so two tabs are
                // never seen superimposed during a transition.
                ForEach(model.tabs) { tab in
                    let isSelected = tab.id == model.selectedID
                    TabContent(model: model, tab: tab, isSelected: isSelected)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.page)
                        .zIndex(isSelected ? 1 : 0)
                        .allowsHitTesting(isSelected)
                        .accessibilityHidden(!isSelected)
                        .transition(.identity)
                        .transaction { t in
                            t.animation = nil
                            t.disablesAnimations = true
                        } body: { view in
                            view.opacity(isSelected ? 1 : 0)
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.page)
        }
        .background(Color.window.ignoresSafeArea())
        .ignoresSafeArea()
        .tint(.primary)
        .background(WindowAccessor { WindowChrome.configure($0) })
        .sheet(item: Binding(get: { model.verification.map(VerificationItem.init) },
                             set: { model.verification = $0?.site })) { item in
            VerificationSheet(model: model, site: item.site)
        }
        .alert("Cancellare cronologia e cache?", isPresented: Binding(get: { model.confirmClearData }, set: { model.confirmClearData = $0 })) {
            Button("Annulla", role: .cancel) {}
            Button("Cancella tutto", role: .destructive) { model.clearAllData() }
        } message: {
            Text("Verranno rimossi cronologia delle ricerche, elenchi salvati, preferenze di rilevanza e cache delle foto.")
        }
        .onAppear {
            ClickAway.install()
            Snapshots.attach(model)
        }
    }
}

struct VerificationItem: Identifiable {
    let site: Site
    var id: String { site.rawValue }
}

struct TabContent: View {
    let model: AppModel
    let tab: BrowserTab
    let isSelected: Bool

    var body: some View {
        switch tab.page {
        case .start: StartPage(model: model, tab: tab, isSelected: isSelected)
        case .results: ResultsPage(model: model, tab: tab)
        }
    }
}
