import AppKit
import SwiftUI

/// System colours, light or dark with the system (as in Maintenance): no fixed black, no accent blue.
enum TypeScale {
    static let title: CGFloat = 21
    static let large: CGFloat = 15
    static let body: CGFloat = 13
    static let small: CGFloat = 11
}

extension Color {
    static let strong = Color.primary
    static let soft = Color.primary.opacity(0.75)
    static let listNumber = Color(nsColor: .secondaryLabelColor)
    static let quiet = Color(nsColor: .secondaryLabelColor)
    static let line = Color(nsColor: .separatorColor)
    /// The tab strip, as the window's own colour.
    static let window = Color(nsColor: .windowBackgroundColor)
    /// The page under the tabs: a step lighter than the strip, so the selected tab and the page
    /// read as one sheet over it (as in Chrome).
    static let page = Color.adaptive(light: NSColor(white: 0.985, alpha: 1), dark: NSColor(white: 0.205, alpha: 1))
    /// Raised controls (selected tab, search field, selected segment): lighter still, with an edge
    /// and a soft shadow, as Reeder's selection.
    static let raised = Color.adaptive(light: .white, dark: NSColor(white: 0.27, alpha: 1))
    static let edge = Color.adaptive(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.09))
    static let shadow = Color.adaptive(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 0, alpha: 0.40))
    /// Edge and shadow of raised controls (fields, menus, buttons): softer than `edge`/`shadow`,
    /// which stay for sheets, panels and images (Reeder §2, §3).
    static let raisedEdge = Color.adaptive(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.07))
    static let raisedShadow = Color.adaptive(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 0, alpha: 0.25))

    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

extension View {
    /// A slightly raised surface: lighter fill, hairline edge, soft shadow.
    func raised<S: InsettableShape>(_ shape: S, strong: Bool = false) -> some View {
        background(
            shape.fill(Color.raised)
                .shadow(color: Color.raisedShadow, radius: strong ? 3 : 1.5, y: 1)
                .overlay(shape.strokeBorder(Color.raisedEdge, lineWidth: 1))
        )
    }
}

enum Motion {
    static let standard = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.25)
    static let hover = Animation.easeOut(duration: 0.12)
    /// Tabs opening, closing, sliding.
    static let tab = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.28)
    static let enter = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.36)

    /// Snapshot runs can slow every tab motion down to look at it frame by frame.
    @MainActor static var slow: Double = 1

    @MainActor static func tabMotion(reduce: Bool) -> Animation {
        reduce ? .easeInOut(duration: 0.18) : Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.28 * slow)
    }

    @MainActor static var dividerFade: Animation {
        .easeInOut(duration: 0.18 * slow)
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Color.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// Text button in the suite style: quiet, soft on hover.
struct QuietButton: View {
    let title: String
    var size: CGFloat = TypeScale.body
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hover ? Color.strong : Color.soft)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
    }
}

/// Round icon button (close tab, new tab).
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 26
    var symbolSize: CGFloat = 12
    var weight: Font.Weight = .semibold
    var rotation: Double = 0
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: weight))
                .rotationEffect(.degrees(rotation))
                .foregroundStyle(hover ? Color.strong : Color.soft)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.primary.opacity(hover ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
    }
}

/// Small white spinner (the system one can pick up the accent colour).
struct Spinner: View {
    var size: CGFloat = 12
    var color: Color = .soft
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0.15, to: 0.85)
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .onAppear {
                guard !Motion.reduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true }
            }
    }
}

/// The scroll bar floats over the content as a bare knob (no track), whatever the system's
/// "show scroll bars" setting: a bar that takes room would narrow the grid and reflow it
/// every time it appears.
struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { v.apply() }

    final class Probe: NSView {
        private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
        private var styleWatch: NSKeyValueObservation?
        private weak var watched: NSScrollView?

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            apply()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let sv = enclosingScrollView else { return }
            if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
            sv.autohidesScrollers = true
            if sv.hasHorizontalScroller { sv.hasHorizontalScroller = false }
            guard watched !== sv else { return }
            watched = sv
            // The system (and SwiftUI, when the content first outgrows the view) can set the
            // style back: put ours back at once, before the grid is laid out at a narrower width.
            styleWatch = sv.observe(\.scrollerStyle, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.apply() }
            }
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.apply() }
            })
            if let doc = sv.documentView {
                doc.postsFrameChangedNotifications = true
                observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: doc, queue: nil) { [weak sv] _ in
                    MainActor.assumeIsolated {
                        if let sv, sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
                    }
                })
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

extension View {
    /// Put inside a ScrollView's content: see OverlayScroller.
    func overlayScroller() -> some View { background(OverlayScroller().frame(width: 0, height: 0)) }
}
