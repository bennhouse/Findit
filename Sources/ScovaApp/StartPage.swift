import ScovaCore
import SwiftUI

/// The opening tab: one search field, and the past searches under it.
struct StartPage: View {
    let model: AppModel
    let tab: BrowserTab
    let isSelected: Bool
    @State private var text = ""
    @FocusState private var focused: Bool
    @AppStorage("historyOpen") private var historyOpen = true

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 0).frame(height: max(48, geo.size.height * 0.24))
                        .overlayScroller()
                    Text("Cerca su Subito e Vinted")
                        .font(.system(size: TypeScale.title, weight: .semibold))
                        .foregroundStyle(Color.strong)
                        .padding(.bottom, 18)
                    SearchField(text: $text, focused: $focused) { model.search(text, in: tab) }
                    HistorySection(model: model, open: $historyOpen)
                        .padding(.top, 28)
                }
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.automatic)
        }
        .overlay(alignment: .topLeading) {
            // Only shown when the user navigated back here from a search in this tab, never on an
            // empty new tab; positioned identically to ResultsBar so Forward stays under the cursor.
            if tab.canGoForward {
                NavButtons(model: model, tab: tab)
                    .padding(.leading, 28)
                    .padding(.top, 12 + (SavedTile.height - 28) / 2)
                    .transition(.opacity)
            }
        }
        .onAppear { if isSelected { focusSoon() } }
        .onChange(of: tab.focusRequest) { if isSelected { focusSoon() } }
    }

    private func focusSoon() {
        DispatchQueue.main.async {
            guard isSelected else { return }
            focused = true
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: TypeScale.large, weight: .medium))
                .foregroundStyle(Color.quiet)
            // The field's own prompt moves up a little when the field takes focus (AppKit draws
            // it in another place while editing): a plain text under the field stays still.
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: TypeScale.large))
                .foregroundStyle(Color.strong)
                .focused(focused)
                .focusEffectDisabled()
                .onSubmit(submit)
                .background(alignment: .leading) {
                    if text.isEmpty {
                        Text("Prodotto o modello, per esempio BenQ W1070")
                            .font(.system(size: TypeScale.large))
                            .foregroundStyle(Color.quiet)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                }
            if !text.isEmpty {
                IconButton(symbol: "arrow.right", size: 26, symbolSize: 12, label: "Cerca", action: submit)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 46)
        .raised(RoundedRectangle(cornerRadius: 23), strong: focused.wrappedValue)
        .overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(Color.primary.opacity(focused.wrappedValue ? 0.14 : 0)))
        .animation(Motion.hover, value: focused.wrappedValue)
        .animation(Motion.standard, value: text.isEmpty)
    }
}

struct HistorySection: View {
    let model: AppModel
    @Binding var open: Bool

    var body: some View {
        let entries = model.history.entries
        VStack(alignment: .leading, spacing: 0) {
            if !entries.isEmpty {
                Button {
                    withAnimation(Motion.standard) { open.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Cronologia")
                            .font(.system(size: TypeScale.body, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Text("\(entries.count)")
                            .font(.system(size: TypeScale.small).monospacedDigit())
                            .foregroundStyle(Color.quiet)
                    }
                    .foregroundStyle(Color.soft)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cronologia, \(entries.count) ricerche")
                .accessibilityValue(open ? "Aperta" : "Chiusa")

                if open {
                    VStack(spacing: 0) {
                        ForEach(entries) { entry in
                            HistoryRow(model: model, entry: entry)
                                .transition(.opacity)
                        }
                    }
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.standard, value: entries)
    }
}

struct HistoryRow: View {
    let model: AppModel
    let entry: HistoryEntry
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.query)
                    .font(.system(size: TypeScale.large))
                    .foregroundStyle(Color.strong)
                    .lineLimit(1)
                HStack(spacing: 0) {
                    Text(Self.when(entry.date))
                    Text(" · \(entry.count) annunci, \(entry.cleanCount) senza segnali strani")
                    if entry.newCount > 0 {
                        Text(" · \(entry.newCount) nuovi").foregroundStyle(Color.strong)
                    }
                }
                .font(.system(size: TypeScale.small).monospacedDigit())
                .foregroundStyle(Color.quiet)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                IconButton(symbol: "arrow.clockwise", size: 28, symbolSize: 12, label: "Aggiorna") { model.open(entry, refresh: true) }
                IconButton(symbol: "magnifyingglass", size: 28, symbolSize: 13, label: "Apri") { model.open(entry) }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.open(entry) }
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .contextMenu {
            Button("Apri") { model.open(entry) }
            Button("Aggiorna") { model.open(entry, refresh: true) }
            Button("Rimuovi dalla cronologia") { withAnimation(Motion.standard) { model.history.remove(entry.id) } }
        }
    }

    static func when(_ date: Date) -> String { DateText.when(date) }
}

/// "oggi 14:05", "ieri 09:12", "3 dic", "3 dic 2025". Not tied to a view: the results list
/// prepares its text off the main thread.
enum DateText {
    static func when(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "oggi \(time)" }
        if cal.isDateInYesterday(date) { return "ieri \(time)" }
        if cal.component(.year, from: date) == cal.component(.year, from: .now) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
