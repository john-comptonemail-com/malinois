//
//  BadgeFlow.swift
//  Malinois
//
//  The badges under an entry of the Event Log: each whole, its symbol beside its words, on as many lines as they need.
//

import SwiftUI

/// Puts its pieces beside each other, each as wide as it wants to be, and begins a new line where the next no longer fits. One that is wider than a whole
/// line has a line to itself and that much room. On a line all stand on one baseline of text, whatever the height of their symbols. In an `HStack` each piece
/// was offered an equal share, and three or four broke inside their words.
struct BadgeFlow: Layout {
    /// What is known of a piece: how large it is, and where its first line of text stands.
    struct Piece: Equatable {
        var size: CGSize
        var baseline: CGFloat
    }

    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 2

    /// Pure (unit-tested): where each of `pieces` stands in a room `width` wide, and how large all of them are together.
    func places(_ pieces: [Piece], in width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = [], top: CGFloat = 0, widest: CGFloat = 0
        var line: [(x: CGFloat, piece: Piece)] = [], x: CGFloat = 0
        func endLine() {
            let above = line.map(\.piece.baseline).max() ?? 0
            let below = line.map { $0.piece.size.height - $0.piece.baseline }.max() ?? 0
            origins += line.map { CGPoint(x: $0.x, y: top + above - $0.piece.baseline) }
            widest = max(widest, line.last.map { $0.x + $0.piece.size.width } ?? 0)
            top += above + below
            line = []
            x = 0
        }
        for piece in pieces {
            if !line.isEmpty, x + piece.size.width > width {
                endLine()
                top += lineSpacing
            }
            line.append((x, piece))
            x += piece.size.width + spacing
        }
        endLine()
        return (origins, CGSize(width: widest, height: top))
    }

    private func pieces(_ subviews: Subviews, in width: CGFloat) -> [Piece] {
        subviews.map { subview in
            let ideal = subview.dimensions(in: .unspecified)
            let drawn = ideal.width <= width ? ideal : subview.dimensions(in: ProposedViewSize(width: width, height: nil))
            return Piece(size: CGSize(width: drawn.width, height: drawn.height), baseline: drawn[VerticalAlignment.firstTextBaseline])
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        return places(pieces(subviews, in: width), in: width).size
    }

    /// In the room of the same proposal as the size was made for: `bounds` can be a fraction of a point narrower, and a line would break anew.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = proposal.width ?? .infinity
        let pieces = pieces(subviews, in: width)
        for (index, origin) in places(pieces, in: width).origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(pieces[index].size))
        }
    }
}

/// One badge: its symbol, which VoiceOver skips, beside its words. Not a `Label`, which in a list gives its symbol a column of its own, more than twice as wide
/// as the symbol. Where even a whole line is too narrow for its longest word, as a device's name can be at the largest text, it is drawn smaller. A word is
/// broken only where no size makes it fit.
struct EntryBadge: View {
    let words: String
    let symbol: String
    var font: Font = .caption2

    /// Where a badge is laid out, for a test. Never drawn.
    static func frame(_ words: String) -> String { "Badge: " + words }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            badge(Text(words)).fixedSize()
            wrapped(upTo: .accessibility5)
            wrapped(upTo: .accessibility3)
            wrapped(upTo: .accessibility1)
            wrapped(upTo: .xLarge)
            wrapped(upTo: .xSmall)
            badge(Text(words)).dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .reportedOnScreen(words)
        .reportedFrame(Self.frame(words))
    }

    private func badge(_ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).accessibilityHidden(true)
            text
        }
        .font(font)   // named here: in a list a text without a font of its own takes no notice of a limit on its size
    }

    /// On several lines, at the owner's text size but no larger than `largest`, needing no more room than its widest word: its words, one over the other and
    /// never seen, are what `ViewThatFits` measures.
    private func wrapped(upTo largest: DynamicTypeSize) -> some View {
        ZStack(alignment: .topLeading) {
            MainActorForEach(Set(words.split(separator: " ").map(String.init)).sorted(), id: \.self) { word in
                badge(Text(word)).fixedSize().hidden().accessibilityHidden(true)
            }
            badge(Text(words)).frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .dynamicTypeSize(...largest)
    }
}

extension String {
    /// The word that needs the most room, by its letters.
    var longestWord: String {
        let words: [Substring] = split(separator: " ")
        return String(words.max { $0.count < $1.count } ?? "")
    }
}
