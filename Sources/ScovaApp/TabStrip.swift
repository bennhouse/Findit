import ScovaCore
import SwiftUI

/// The top bar: traffic lights, the tabs, and "+" at the top right. It is also the window's
/// title bar: dragging its empty part moves the window, double-clicking zooms it.
struct TabStrip: View {
    let model: AppModel
    @State private var hovering = false
    @State private var hoveredID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let plusArea: CGFloat = 46
    private let maxTab: CGFloat = 228
    private let minTab: CGFloat = 64
    /// Floor when many tabs are open so "+" never overflows off the right edge of the window.
    private let compactMinTab: CGFloat = 28

    private var leadingInset: CGFloat {
        model.fullScreen ? WindowChrome.fullScreenInset : WindowChrome.lightsWidth
    }

    var body: some View {
        GeometryReader { geo in
            let available = max(0, geo.size.width - leadingInset - plusArea - 8)
            let weight = model.tabs.reduce(0) { $0 + $1.presence }
            let rawSlot = available / max(weight, 1)
            let natural = min(maxTab, rawSlot)
            let slot = model.frozenSlot.map { min($0, natural * 4) } ?? natural
            let clampedSlot = max(0, min(maxTab, min(rawSlot, slot)))
            ZStack(alignment: .topLeading) {
                // The empty strip behaves like a title bar.
                Color.window
                    .contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .onTapGesture(count: 2) { WindowChrome.doubleClick() }
                // The line under the strip runs behind the tabs: the selected one covers it and
                // joins the page.
                VStack { Spacer(); Hairline() }
                    .allowsHitTesting(false)

                // The selected tab's sheet is one shape under all the tabs: when the selection
                // moves it slides there, and no other tab's title is ever drawn under it.
                if let frame = selectedFrame(slot: clampedSlot) {
                    SelectedTabBackground()
                        .opacity(min(1, frame.width / 24))
                        .frame(width: frame.width + 2 * ChromeTabShape.foot, height: WindowChrome.stripHeight - 6)
                        .offset(x: frame.minX - ChromeTabShape.foot, y: 6)
                        .allowsHitTesting(false)
                }

                HStack(spacing: 0) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabButton(
                            model: model,
                            tab: tab,
                            width: clampedSlot * tab.presence,
                            selected: tab.id == model.selectedID,
                            running: tab.status == .running,
                            hasLeadingSeparator: index > 0,
                            showSeparator: index > 0 && showsSeparator(before: index),
                            onHoverChange: { isHovered in
                                if isHovered {
                                    hoveredID = tab.id
                                } else if hoveredID == tab.id {
                                    hoveredID = nil
                                }
                            },
                            onClose: { model.close(tab.id, keepWidth: true) }
                        )
                        .transition(.identity)
                    }
                    // Right after the last tab, as in Chrome: it moves along as tabs open and close.
                    IconButton(symbol: "plus", size: 28, symbolSize: 13, label: "Nuova scheda") {
                        model.newTab()
                    }
                    .padding(.leading, 6)
                    .frame(height: WindowChrome.stripHeight - 6)
                    .offset(y: -WindowChrome.contentLift)
                }
                .padding(.leading, leadingInset)
                .frame(height: WindowChrome.stripHeight, alignment: .bottom)
                .onChange(of: natural, initial: true) { _, v in model.lastSlot = v }

            }
            .onHover { h in
                hovering = h
                if !h {
                    hoveredID = nil
                    model.releaseFrozenWidth()
                }
            }
        }
        .onChange(of: reduceMotion) { _, _ in }
        .frame(height: WindowChrome.stripHeight)
    }

    /// Where the selected tab is in the strip.
    private func selectedFrame(slot: CGFloat) -> CGRect? {
        var x = leadingInset
        for tab in model.tabs {
            let w = slot * tab.presence
            if tab.id == model.selectedID { return CGRect(x: x, y: 0, width: w, height: 0) }
            x += w
        }
        return nil
    }

    /// Chrome hides the line between two tabs when either is selected or under the pointer.
    private func showsSeparator(before index: Int) -> Bool {
        let a = model.tabs[index - 1], b = model.tabs[index]
        return a.id != model.selectedID && b.id != model.selectedID
            && a.id != hoveredID && b.id != hoveredID
            && !a.closing && !b.closing
    }
}

private struct TabButton: View {
    let model: AppModel
    let tab: BrowserTab
    let width: CGFloat
    let selected: Bool
    /// Given by the strip, as well as on the tab: see ResultsInfo.status.
    let running: Bool
    let hasLeadingSeparator: Bool
    let showSeparator: Bool
    let onHoverChange: (Bool) -> Void
    let onClose: () -> Void
    @State private var hover = false

    var body: some View {
        let showClose = (selected || hover) && width >= 52
        let contentOpacity = min(1, max(0, (tab.presence - 0.15) / 0.35))
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: ChromeTabShape.defaultRadius)
                .fill(Color.primary.opacity(0.05))
                .padding(.horizontal, 3)
                .padding(.top, 0)
                .padding(.bottom, 4)
                .opacity(!selected && hover ? 1 : 0)
                .animation(Motion.hover, value: hover)
                .animation(Motion.hover, value: selected)
            if hasLeadingSeparator {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 1, height: 16)
                    .offset(x: -0.5, y: -WindowChrome.contentLift)
                    .opacity(showSeparator ? min(1, tab.presence) : 0)
                    .animation(Motion.dividerFade, value: showSeparator)
            }
            HStack(spacing: 7) {
                Group {
                    if running {
                        Spinner(size: 11)
                    } else {
                        Image(systemName: tab.page == .start ? "plus.magnifyingglass" : "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(selected ? Color.soft : Color.quiet)
                    }
                }
                .frame(width: 14)
                Text(tab.title)
                    .font(.system(size: TypeScale.body, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Color.strong : Color.soft)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .mask(
                        // Long titles fade out at the right edge instead of an ellipsis.
                        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                    )
                if showClose {
                    IconButton(symbol: "xmark", size: 18, symbolSize: 8.5, weight: .bold, label: "Chiudi scheda", action: onClose)
                        .transition(.opacity)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            // Narrower than its content while opening or closing: cut on the right, never
            // spilling onto the tab before it.
            .frame(width: max(0, width), alignment: .leading)
            .clipped()
            // On the traffic lights' line.
            .offset(y: -WindowChrome.contentLift)
            .opacity(contentOpacity)
        }
        .frame(width: max(0, width), height: WindowChrome.stripHeight - 6)
        .contentShape(Rectangle())
        .onAppear {
            guard tab.presence == 0, !tab.closing else { return }
            DispatchQueue.main.async {
                model.animateOpen(tab)
            }
        }
        .onTapGesture { model.select(tab.id) }
        .onHover { h in
            withAnimation(Motion.hover) { hover = h }
            onHoverChange(h)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .allowsHitTesting(!tab.closing)
    }
}

struct SelectedTabBackground: View {
    var body: some View {
        ZStack {
            ChromeTabShape()
                .fill(Color.page)
                .shadow(color: Color.shadow, radius: 2, y: 0)
            ChromeTabShape(open: true)
                .stroke(Color.edge, lineWidth: 1)
        }
    }
}

/// Chrome's tab: rounded top corners and small outward curves ("feet") at the bottom that
/// merge into the bar below.
struct ChromeTabShape: Shape {
    static let foot: CGFloat = 7
    static let defaultRadius: CGFloat = 9
    var radius: CGFloat = defaultRadius
    /// Only the outline, without the bottom edge (for the hairline border).
    var open = false

    func path(in rect: CGRect) -> Path {
        // A tab only a few points wide (opening or closing) gets smaller corners instead of
        // curves that cross each other.
        let f = Self.foot, r = min(radius, max(0, (rect.width - 2 * f) / 2))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.maxY - f), control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f + r, y: rect.minY), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.minY + r), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        if !open { p.closeSubpath() }
        return p
    }
}
