import ScovaCore
import SwiftUI

/// Muted "cartoncino" tones for the stickers on the photos: a paper colour and an ink colour.
/// The same in light and dark, as they sit on the photo, not on the page.
enum Cardboard: CaseIterable {
    case red, yellow, ochre, blue, plum, teal

    var paper: Color {
        switch self {
        case .red: Color(hex: 0xEAD3CB)
        case .yellow: Color(hex: 0xF3E39A)
        case .ochre: Color(hex: 0xEFD3BC)
        case .blue: Color(hex: 0xCFDAE3)
        case .plum: Color(hex: 0xE0D3DE)
        case .teal: Color(hex: 0xCCE0DA)
        }
    }

    var ink: Color {
        switch self {
        case .red: Color(hex: 0x8E3B2D)
        case .yellow: Color(hex: 0x6F5A0C)
        case .ochre: Color(hex: 0x8A4C22)
        case .blue: Color(hex: 0x3A5A73)
        case .plum: Color(hex: 0x6C4A68)
        case .teal: Color(hex: 0x33655B)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension ListingTrait {
    var symbol: String {
        switch self {
        case .notForSale: "nosign"
        case .noShipping: "box.truck"
        case .forParts: "wrench.adjustable"
        case .broken: "exclamationmark.triangle"
        case .incomplete: "puzzlepiece"
        case .business: "storefront"
        case .swap: "arrow.left.arrow.right"
        case .warranty: "receipt"
        case .originalBox: "shippingbox"
        case .unused: "sparkles"
        case .oddPhoto: "photo.badge.exclamationmark"
        }
    }

    var label: String {
        switch self {
        case .notForSale: "non in vendita"
        case .noShipping: "non spedisce"
        case .forParts: "per ricambi"
        case .broken: "guasto segnalato"
        case .incomplete: "incompleto"
        case .business: "negozio"
        case .swap: "valuta scambi"
        case .warranty: "garanzia o scontrino"
        case .originalBox: "scatola originale"
        case .unused: "mai usato"
        case .oddPhoto: "foto diversa dalle altre"
        }
    }

    var tone: Cardboard {
        switch self {
        case .notForSale, .noShipping: .red
        case .forParts: .yellow
        case .broken, .incomplete, .oddPhoto: .ochre
        case .business, .originalBox: .blue
        case .swap: .plum
        case .warranty, .unused: .teal
        }
    }

    /// Adds the odd-photo sticker after the problems, so it is among the four a card shows.
    static func withOddPhoto(_ traits: [ListingTrait]) -> [ListingTrait] {
        guard !traits.contains(.oddPhoto) else { return traits }
        var t = traits
        t.insert(.oddPhoto, at: t.firstIndex { !$0.isProblem } ?? t.count)
        return t
    }

    /// The order on the photo: problems first, then the rest as declared.
    var order: Int { (isProblem ? 0 : 100) + (Self.allCases.firstIndex(of: self) ?? 0) }
}

/// A small round sticker: the trait's symbol in ink on paper. Its label is the tooltip, and
/// the description popup lists them in full.
struct TraitBadge: View {
    let trait: ListingTrait
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Image(systemName: trait.symbol)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(trait.tone.ink)
            if trait == .noShipping {
                // No crossed-out truck in SF Symbols: the slash is drawn, with a paper outline
                // so it reads over the symbol.
                Slash()
                    .stroke(trait.tone.paper, style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
                    .frame(width: size * 0.58, height: size * 0.58)
                Slash()
                    .stroke(trait.tone.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: size * 0.58, height: size * 0.58)
            }
        }
        .frame(width: size, height: size)
        .background(Circle().fill(trait.tone.paper))
        .overlay(Circle().strokeBorder(trait.tone.ink.opacity(0.18), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5)
        .help(trait.label)
        .accessibilityLabel(trait.label)
    }

    private struct Slash: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            return p
        }
    }
}

/// A sticker with its label, for the description popup.
struct TraitLabel: View {
    let trait: ListingTrait

    var body: some View {
        HStack(spacing: 5) {
            TraitBadge(trait: trait, size: 18)
                .shadow(color: .clear, radius: 0)
            Text(trait.label)
                .font(.system(size: TypeScale.small, weight: .medium))
                .foregroundStyle(trait.tone.ink)
        }
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(trait.tone.paper))
    }
}
