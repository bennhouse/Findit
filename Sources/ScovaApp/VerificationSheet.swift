import ScovaCore
import SwiftUI
import WebKit

/// The site's own page, where the user solves the human check. Scova never solves it.
struct VerificationSheet: View {
    let model: AppModel
    let site: Site

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(site.displayName) chiede una verifica")
                        .font(.system(size: TypeScale.large, weight: .semibold))
                        .foregroundStyle(Color.strong)
                    Text("Completala qui sotto, poi premi Riprova.")
                        .font(.system(size: TypeScale.body))
                        .foregroundStyle(Color.quiet)
                }
                Spacer()
                QuietButton(title: "Annulla") {
                    model.releaseVerificationHold()
                    model.verification = nil
                    model.verificationTab = nil
                }
                .keyboardShortcut(.cancelAction)
                QuietButton(title: "Riprova") {
                    model.vinted.simulateVerification = false
                    model.verificationDone()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Hairline()
            WebViewHost(webView: model.vinted.webView)
        }
        .frame(minWidth: 560, idealWidth: 920, maxWidth: 960, minHeight: 380, idealHeight: 680, maxHeight: 700)
        .background(Color.window)
        .onDisappear { model.releaseVerificationHold() }
        .onAppear {
            model.holdForVerification()
            if model.vinted.webView.url == nil, let url = URL(string: "https://\(model.vinted.host)/") {
                model.vinted.webView.load(URLRequest(url: url))
            }
        }
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        // The browser keeps working off screen for the next searches.
        if let web = nsView.subviews.first as? WKWebView {
            web.removeFromSuperview()
            web.translatesAutoresizingMaskIntoConstraints = true
            web.frame = NSRect(x: 0, y: 0, width: 1280, height: 900)
        }
    }
}
