//
//  Item290EntryRowTests.swift
//  MalinoisTests
//
//  An entry of the Event Log, and an event's own screen, at every width and text size: each badge whole, the entry inside the screen, its own words whole at the
//  accessibility sizes. Written before the change, red at that commit unless marked a guard.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290EntryRowTests: XCTestCase {
    private static let names = [nil, "iPhone 17 Pro", "Old iPhone on the shelf by the back door", "Arbeitszimmer"]
    private static let sizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility1, .accessibility5]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290EntryRow")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Every badge of an entry with one to five of them, in the log's own list: there, inside the entry, over no other, and none narrower than its longest word. Red:
    /// they were squeezed into one line and broke inside their words.
    func testEveryBadgeOfAnEntryIsWhole() throws {
        for name in Self.names { for size in Self.sizes { for width in [CGFloat(320), 375, 402] {
            let event = entry(from: name), state = "\(name ?? "this iPhone"), \(size), \(width)"
            let screen = try shownOnScreen(List { NavigationLink { Text("") } label: { EventRow(event: event, isNew: true).reportedFrame("the entry") } }
                .listStyle(.plain).dynamicTypeSize(size), in: CGSize(width: width, height: 1_600))
            let row = try XCTUnwrap(screen.frames["the entry"], state)
            XCTAssertGreaterThanOrEqual(row.minX, 0, "\(state): the entry begins off the screen")
            XCTAssertLessThanOrEqual(row.maxX, width, "\(state): and ends off it")
            var before: [CGRect] = []
            for words in [Event.rightPINWords, name, badge(event)].compactMap({ $0 }) {
                let frame = try XCTUnwrap(screen.frames[EntryBadge.frame(words)], "\(state): no \(words): \(screen.shown)")
                XCTAssertTrue(row.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(state): \(words) \(frame) outside the entry \(row)")
                XCTAssertGreaterThan(frame.width, drawn(words.longestWord, .xSmall), "\(state): \(words) is broken: \(frame)")
                for other in before { XCTAssertFalse(other.insetBy(dx: 0.5, dy: 0.5).intersects(frame), "\(state): \(words) over another") }
                before.append(frame)
            }
        } } }
    }

    /// Two entries that differ in one word alone, "Monitoring armed" and "Monitoring disarmed", at the largest sizes: whole. At the others one line, as before, which an
    /// event of every tripwire shows, whose words need more. Red: one line at every size, and both read "Monitoring …".
    func testAnEntrysOwnWordsAreWholeAtTheAccessibilitySizes() throws {
        for size in Self.sizes { for kind in ["armed", "disarmed", nil] {
            let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: kind == nil ? SensorType.allCases : [], cloudSyncState: .localOnly, stateChange: kind)
            let screen = try shownOnScreen(EventRow(event: event).dynamicTypeSize(size), in: CGSize(width: 320, height: 1_600))
            let frame = try XCTUnwrap(screen.frames[EventRow.summaryFrame])
            func height(_ words: String) -> CGFloat {
                let font: Font = EventRow.isAlarm(event) ? .caption.weight(.semibold) : .caption, text = Text(words).font(font).dynamicTypeSize(size)
                return UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: frame.width + 0.5, height: 10_000)).height
            }
            if kind == nil { XCTAssertGreaterThan(height(event.sensorSummary), height("A") * 1.5, "a control: its words need more than a line, \(size)") }
            let whole = size.isAccessibilitySize ? height(event.sensorSummary) : height("A")
            XCTAssertEqual(frame.height, whole, accuracy: 1, "\(event.sensorSummary), \(size)")
        } }
    }

    /// The line between two entries begins under their text in each, whatever badges they have. Red: it began under a badge's own words.
    func testTheLinesBetweenEntriesBeginAtOnePlace() throws {
        let events = [entry(from: "iPhone 17 Pro"), entry(from: nil), entry(from: nil, pin: false), entry(from: nil)]
        let lines = Lines()
        for event in events {
            // A stack that lines up what it holds by the guide asks for it, as a list does.
            _ = try shownOnScreen(VStack(alignment: .listRowSeparatorLeading) {
                EventRow(event: event).alignmentGuide(.listRowSeparatorLeading) { row in
                    let line = row[explicit: .listRowSeparatorLeading] ?? -1
                    lines.told.append(line)
                    return line
                }
                Color.clear.frame(width: 1, height: 1)   // with nothing beside it nobody asks for the guide
            })
        }
        XCTAssertEqual(Set(lines.told.map { $0.rounded() }), [64], "beside the picture: \(lines.told)")
    }

    // MARK: - An event's own screen

    /// At the accessibility sizes a label and its value that do not fit one line stand under each other, each as wide as it needs: the badge beside "iCloud copy" is
    /// whole. At the ordinary sizes they stand beside each other, as before. Red: beside each other at every size, broken inside their words.
    func testAValueStandsUnderItsLabelWhereALineIsTooNarrow() throws {
        for (size, under) in [(DynamicTypeSize.large, false), (.xxxLarge, false), (.accessibility5, true)] {
            let screen = try shownOnScreen(BesideOrUnder(label: "Triggered by") {
                EntryBadge(words: "Record synced", symbol: "icloud", font: .subheadline)
            }.padding(32).dynamicTypeSize(size), in: CGSize(width: 402, height: 874))
            let badge = try XCTUnwrap(screen.frames[EntryBadge.frame("Record synced")])
            XCTAssertEqual(badge.minX < 40, under, "\(size): \(badge)")
            XCTAssertGreaterThan(badge.width, drawn("synced", .large), "\(size): broken: \(badge)")
        }
    }

    /// Where both fit, the value ends at the right edge at every size. A guard.
    func testAShortValueStaysAtTheRight() throws {
        for size in Self.sizes {
            let screen = try shownOnScreen(BesideOrUnder(label: "A") { Text("B").reportedFrame("the value") }.padding(32).dynamicTypeSize(size))
            XCTAssertEqual(try XCTUnwrap(screen.frames["the value"]).maxX, 402 - 32, accuracy: 1, "\(size)")
        }
    }

    /// Opened, an entry of another device's says which one recorded it, by the name that the log's list shows; one that came without a name is "another device" in both.
    /// Red: nothing said it.
    func testAnEntryOfAnotherDeviceSaysWhichRecordedIt() throws {
        for name in ["iPhone Air", CloudExfiltrator.sanitizedDeviceName("")] {
            let shown = try opened(entry(from: name))
            XCTAssertTrue(shown.contains("Recorded by: " + name), "\(name): \(shown)")
        }
    }

    /// This iPhone's own entry has no such row. A guard.
    func testAnEntryOfThisIPhonesHasNoSuchRow() throws {
        let shown = try opened(entry(from: nil))
        XCTAssertFalse(shown.contains { $0.hasPrefix("Recorded by") }, "\(shown)")
    }

    // MARK: - Helpers

    private func opened(_ event: Event) throws -> [String] {
        let phone = Item265ArmingRig.phone { _ in }
        return try shownOnScreen(NavigationStack { EventDetailView(event: event) }.environmentObject(phone.store).environmentObject(phone.engine)).shown
    }

    private func entry(from device: String?, pin: Bool = true) -> Event {
        let end = Date()
        var event = Event(startDate: end.addingTimeInterval(-4), endDate: end, triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: device)
        event.ownerAttributed = pin
        return event
    }

    private func badge(_ event: Event) -> String { event.cloudSyncState.badge(held: false, setAside: false, recordOnly: event.onlyItsRecordIsKnownSynced) }

    private func drawn(_ text: String, _ size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: Text(text).font(.caption2).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }

    private final class Lines: @unchecked Sendable { var told: [CGFloat] = [] }
}
