//
//  Item290BadgeFlowTests.swift
//  MalinoisTests
//
//  The badges of an entry of the Event Log: whole, each symbol beside its words, on as many lines as they need (`BadgeFlow`, `EntryBadge`). Written before the
//  change, red at that commit.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290BadgeFlowTests: XCTestCase {

    private typealias Piece = BadgeFlow.Piece

    // MARK: - Where the pieces go

    /// Pieces stand beside each other while they fit, and the next line begins under the first. Red: nothing is placed.
    func testAPieceThatDoesNotFitBeginsANewLine() {
        let flow = BadgeFlow(spacing: 10, lineSpacing: 2)
        let pieces = [40.0, 50, 30, 60].map { Piece(size: CGSize(width: $0, height: 14), baseline: 11) }
        let (origins, size) = flow.places(pieces, in: 100)   // 40 + 10 + 50 is just the room
        XCTAssertEqual(origins, [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 0, y: 16), CGPoint(x: 40, y: 16)])
        XCTAssertEqual(size, CGSize(width: 100, height: 30))
        XCTAssertEqual(flow.places(pieces, in: 99).origins.map(\.y), [0, 16, 16, 32].map(CGFloat.init), "a point less, and the second goes down")
    }

    /// The pieces of a line stand on one baseline, whatever stands above and below it. Red: nothing is placed.
    func testThePiecesOfALineStandOnOneBaseline() {
        let pieces = [Piece(size: CGSize(width: 20, height: 14), baseline: 11), Piece(size: CGSize(width: 20, height: 18), baseline: 13)]
        let (origins, size) = BadgeFlow().places(pieces, in: 200)
        XCTAssertEqual(origins.map(\.y), [2, 0])
        XCTAssertEqual(size.height, 18)
    }

    /// Nothing for no pieces, and one that is wider than the room has a line to itself. Red: nothing is placed.
    func testNoPieceAndOneThatIsTooWide() {
        XCTAssertEqual(BadgeFlow().places([], in: 100).size, .zero)
        let pieces = [20.0, 140, 20].map { Piece(size: CGSize(width: $0, height: 14), baseline: 11) }
        XCTAssertEqual(BadgeFlow(lineSpacing: 2).places(pieces, in: 100).origins.map(\.y), [0, 16, 32].map(CGFloat.init))
    }

    // MARK: - Drawn

    private static let names = ["iPhone 17 Pro", "Old iPhone on the shelf by the back door", "Arbeitszimmer", "Donaudampfschifffahrtsgesellschaft",
                                "iiiiiiii WWWWWW"]   // the wider word has fewer letters

    /// In a list as the Event Log's, at every width and at the ordinary and the largest text sizes: no badge is broken inside a word, cut or drawn outside its
    /// line, and none lies over another. A word that no text size makes fit may break, and is as whole. Red: they stand in one line, each squeezed.
    func testEveryBadgeIsWholeAtEveryWidthAndTextSize() throws {
        for name in Self.names {
            let badges = [("Right PIN entered", "key.fill"), (name, "icloud.and.arrow.down"), ("Record synced", "icloud")]
            for width in [CGFloat(320), 375, 402] { for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
                let state = "\(name), \(width), \(size)", room = width - 160   // about what an entry's text has beside its picture and the arrow
                let screen = try shownOnScreen(List {
                    BadgeFlow { ForEach(badges, id: \.0) { @Sendable badge in EntryBadge(words: badge.0, symbol: badge.1) } }
                        .frame(width: room, alignment: .leading)
                        .reportedFrame("the badges")
                }.listStyle(.plain).dynamicTypeSize(size), in: CGSize(width: width, height: 1_600))
                let all = try XCTUnwrap(screen.frames["the badges"], state)
                var frames: [CGRect] = []
                for (words, symbol) in badges {
                    let frame = try XCTUnwrap(screen.frames[EntryBadge.frame(words)], "\(state): no \(words)")
                    XCTAssertGreaterThanOrEqual(frame.minX, all.minX - 0.5, "\(state): \(words) \(frame)")
                    XCTAssertLessThanOrEqual(frame.maxX, all.minX + room + 0.5, "\(state): \(words) \(frame)")
                    XCTAssertTrue(isWhole(words, symbol, in: frame, upTo: size, room: room), "\(state): \"\(words)\" is broken or cut: \(frame)")
                    for other in frames { XCTAssertFalse(other.insetBy(dx: 0.5, dy: 0.5).intersects(frame), "\(state): \(words) over another") }
                    frames.append(frame)
                }
            } }
        }
    }

    /// At the ordinary text size a short badge is no wider than its symbol and its words: no column of a list's. Red: a `Label` had one.
    func testASymbolStandsBesideItsWords() throws {
        let screen = try shownOnScreen(List { BadgeFlow { EntryBadge(words: "iCloud synced", symbol: "icloud") } }.listStyle(.plain))
        let frame = try XCTUnwrap(screen.frames[EntryBadge.frame("iCloud synced")])
        XCTAssertLessThan(frame.width, drawn("iCloud synced", .large).width + 24, "\(frame)")
        XCTAssertGreaterThan(frame.width, drawn("iCloud synced", .large).width + 8, "its symbol is there: \(frame)")
    }

    /// Whether `frame` holds a badge of `words` that no word of is broken: at the owner's size, or at a smaller one where the widest word needs it, it is as wide as
    /// that word at least, and tall enough for all its lines at that width.
    private func isWhole(_ words: String, _ symbol: String, in frame: CGRect, upTo largest: DynamicTypeSize, room: CGFloat) -> Bool {
        func widest(_ size: DynamicTypeSize) -> CGFloat { words.split(separator: " ").map { drawn(String($0), size).width }.max() ?? 0 }
        let mayBreak = widest(.xSmall) + symbolWidth(symbol, .xSmall) > room
        return DynamicTypeSize.allCases.filter { $0 <= largest }.contains { size in
            let width = frame.width - symbolWidth(symbol, size)
            guard mayBreak || widest(size) <= width + 1 else { return false }
            let text = UIHostingController(rootView: Text(words).font(.caption2).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: width + 1, height: 10_000))
            return frame.height >= text.height - 1 && frame.height <= text.height + drawn("A", size).height
        }
    }

    private func drawn(_ text: String, _ size: DynamicTypeSize) -> CGSize {
        UIHostingController(rootView: Text(text).font(.caption2).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    /// With its gap to the words.
    private func symbolWidth(_ symbol: String, _ size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: Image(systemName: symbol).font(.caption2).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 1_000, height: 1_000)).width + 4
    }
}
