import ScovaCore
import SwiftUI

/// The top bar: traffic lights, the tabs, and "+" at the top right. It is also the window's
/// title bar: dragging its empty part moves the window, double-clicking zooms it.
struct TabStrip: View {
    let model: AppModel
    @State private var hovering = false
    @State private var hoveredID: UUID?
    /// The tab being dragged to a new place, if any.
    @State private var drag: TabDrag?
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

                // Under the pointer, an unselected tab shows the selected one's own shape (same
                // top, corners and feet) in a faint tint. Drawn behind the bottom hairline and the
                // selected tab's sheet so its feet never overlap the active tab.
                HStack(spacing: 0) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        let width = max(0, clampedSlot * tab.presence)
                        let showHover = drag == nil && hoveredID == tab.id && tab.id != model.selectedID && !tab.closing
                        Color.clear
                            .frame(width: width, height: WindowChrome.stripHeight - 6)
                            .background(alignment: .leading) {
                                ChromeTabShape()
                                    .fill(Color.primary.opacity(0.05))
                                    .frame(width: width + 2 * ChromeTabShape.foot, height: WindowChrome.stripHeight - 6)
                                    .offset(x: -ChromeTabShape.foot)
                                    .opacity(showHover ? min(1, width / 24) : 0)
                                    .animation(Motion.hover, value: showHover)
                            }
                            .transition(.identity)
                            .offset(x: dragOffset(for: index, slot: clampedSlot))
                    }
                }
                .padding(.leading, leadingInset)
                .frame(height: WindowChrome.stripHeight, alignment: .bottom)
                .allowsHitTesting(false)

                // The line under the strip runs behind the selected tab: the selected one covers
                // it and joins the page.
                VStack { Spacer(); Hairline() }
                    .allowsHitTesting(false)

                // The selected tab's sheet is one shape under all the tabs: when the selection
                // moves it slides there, and no other tab's title is ever drawn under it.
                // While the selected tab is dragged it carries its own sheet, above the tabs that
                // slide under it.
                if drag?.id != model.selectedID, let frame = selectedFrame(slot: clampedSlot) {
                    SelectedTabBackground()
                        .opacity(min(1, frame.width / 24))
                        .frame(width: frame.width + 2 * ChromeTabShape.foot, height: WindowChrome.stripHeight - 6)
                        .offset(x: frame.minX - ChromeTabShape.foot, y: 6)
                        .allowsHitTesting(false)
                }

                let visual = visualOrder
                HStack(spacing: 0) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        let v = visual.firstIndex { $0.id == tab.id } ?? index
                        let dragged = drag?.id == tab.id
                        TabButton(
                            model: model,
                            tab: tab,
                            width: clampedSlot * tab.presence,
                            selected: tab.id == model.selectedID,
                            running: tab.status == .running,
                            lifted: dragged,
                            hasLeadingSeparator: v > 0,
                            showSeparator: v > 0 && showsSeparator(in: visual, before: v),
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
                        .offset(x: dragOffset(for: index, slot: clampedSlot))
                        // The dragged tab stays glued to the pointer even when a neighbour steps
                        // aside in the same update; only the drop glides.
                        .transaction { if dragged && drag?.settling == false { $0.animation = nil } }
                        .zIndex(dragged ? 1 : 0)
                        .gesture(dragGesture(for: tab, slot: clampedSlot))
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
                // A tab opened or removed mid-drag (⌘T, ⌘W) makes the drag's indices stale: the
                // dragged tab glides back and the drag starts over from the pointer.
                .onChange(of: model.tabs.map(\.id)) { _, _ in
                    guard let d = drag, !d.settling else { return }
                    withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion)) { drag = nil }
                }

            }
            .coordinateSpace(.named(Self.space))
            // The strip sits where AppKit's title bar moves the window on any drag: over a tab,
            // and while one is dragged, the window stays put so the tab can move instead.
            .onChange(of: hoveredID != nil || drag != nil) { _, onTab in
                WindowChrome.mainWindow?.isMovable = !onTab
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

    // MARK: Dragging tabs to a new place

    private static let space = "tabstrip"

    private struct TabDrag {
        let id: UUID
        /// Index in model.tabs when the drag began (the order stays put until the drop).
        let from: Int
        /// Where the tab will go: its index among the other tabs.
        var target: Int
        /// Pointer x minus the tab's left edge, so the tab keeps its place under the pointer.
        let grab: CGFloat
        /// How far the dragged tab is drawn from its slot.
        var offset: CGFloat
        /// Dropped and gliding into its slot.
        var settling = false
    }

    /// The tabs in the order they are seen: during a drag the dragged one sits at its target.
    private var visualOrder: [BrowserTab] {
        guard let drag, drag.from < model.tabs.count else { return model.tabs }
        var order = model.tabs
        let tab = order.remove(at: drag.from)
        order.insert(tab, at: min(drag.target, order.count))
        return order
    }

    private func originX(_ index: Int, slot: CGFloat) -> CGFloat {
        leadingInset + model.tabs.prefix(index).reduce(0) { $0 + slot * $1.presence }
    }

    /// The dragged tab follows the pointer; the tabs between its slot and its target step aside
    /// by its width.
    private func dragOffset(for index: Int, slot: CGFloat) -> CGFloat {
        guard let drag, drag.from < model.tabs.count else { return 0 }
        if index == drag.from { return drag.offset }
        let width = slot * model.tabs[drag.from].presence
        let k = index < drag.from ? index : index - 1
        return (k >= drag.target ? width : 0) - (index > drag.from ? width : 0)
    }

    private func dragGesture(for tab: BrowserTab, slot: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in dragChanged(tab, value, slot: slot) }
            .onEnded { _ in dragEnded(slot: slot) }
    }

    private func dragChanged(_ tab: BrowserTab, _ value: DragGesture.Value, slot: CGFloat) {
        // A drag whose end was never reported would block every later one.
        if let d = drag, d.id != tab.id, !d.settling { drag = nil }
        if drag == nil {
            guard !tab.closing, model.tabs.filter({ !$0.closing }).count > 1,
                  let from = model.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
            // As in Chrome, the tab taken is the one shown, at once.
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                model.selectedID = tab.id
                drag = TabDrag(id: tab.id, from: from, target: from,
                               grab: value.startLocation.x - originX(from, slot: slot), offset: 0)
            }
        }
        guard var d = drag, d.id == tab.id, !d.settling, d.from < model.tabs.count else { return }

        let width = slot * model.tabs[d.from].presence
        let others = model.tabs.enumerated().filter { $0.offset != d.from }.map(\.element)
        let total = model.tabs.reduce(0) { $0 + slot * $1.presence }
        // Kept inside the row of tabs.
        let minX = min(max(value.location.x - d.grab, leadingInset), leadingInset + total - width)
        d.offset = minX - originX(d.from, slot: slot)

        // Past half of a neighbour, the tab takes its place.
        var target = d.target
        func center(_ k: Int) -> CGFloat {
            leadingInset + others.prefix(k).reduce(0) { $0 + slot * $1.presence }
                + (k >= target ? width : 0) + slot * others[k].presence / 2
        }
        while target < others.count, minX + width > center(target) { target += 1 }
        while target > 0, minX < center(target - 1) { target -= 1 }

        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { drag = d }
        if target != d.target {
            withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion)) { drag?.target = target }
        }
    }

    /// The tab glides into its new slot; only then the order changes, with nothing moving.
    private func dragEnded(slot: CGFloat) {
        guard let d = drag, !d.settling, d.from < model.tabs.count else { return }
        let others = model.tabs.enumerated().filter { $0.offset != d.from }.map(\.element)
        let finalX = leadingInset + others.prefix(d.target).reduce(0) { $0 + slot * $1.presence }
        withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion), completionCriteria: .logicallyComplete) {
            drag?.offset = finalX - originX(d.from, slot: slot)
            drag?.settling = true
        } completion: {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                model.moveTab(d.id, to: d.target)
                drag = nil
            }
        }
    }

    /// Chrome hides the line between two tabs when either is selected or under the pointer.
    private func showsSeparator(in order: [BrowserTab], before index: Int) -> Bool {
        let a = order[index - 1], b = order[index]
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
    /// Being dragged: drawn with its own sheet, above the other tabs.
    let lifted: Bool
    let hasLeadingSeparator: Bool
    let showSeparator: Bool
    let onHoverChange: (Bool) -> Void
    let onClose: () -> Void
    @State private var hover = false

    var body: some View {
        let showClose = (selected || hover) && width >= 52
        let contentOpacity = min(1, max(0, (tab.presence - 0.15) / 0.35))
        ZStack(alignment: .leading) {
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
                // Both weights are always laid out and only their opacity changes: animating the
                // font itself (regular -> medium as a sliding tab becomes the selected one) made
                // the glyphs slip inside the tab and land with a bounce.
                ZStack(alignment: .leading) {
                    Text(tab.title)
                        .font(.system(size: TypeScale.body, weight: .regular))
                        .foregroundStyle(Color.soft)
                        .opacity(selected ? 0 : 1)
                    Text(tab.title)
                        .font(.system(size: TypeScale.body, weight: .medium))
                        .foregroundStyle(Color.strong)
                        .opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                }
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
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
        .background(alignment: .leading) {
            if lifted {
                SelectedTabBackground()
                    .frame(width: max(0, width) + 2 * ChromeTabShape.foot, height: WindowChrome.stripHeight - 6)
                    .offset(x: -ChromeTabShape.foot)
                    .allowsHitTesting(false)
            }
        }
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
