//
//  Item279RateRowTests.swift
//  MalinoisTests
//
//  BACKLOG 279, built as step 6 of item 278: Rate Malinois is the last row of Settings' overview and opens the App Store's
//  review page for Malinois (the owner, 2026-12-21: "let's also add Rate malinois as a 9th row"). With and without Pro;
//  not under Guided Access, where a tap could do nothing. Where the address points is `CoreTypesTests`'. Written before the
//  change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item279RateRowTests: XCTestCase {

    private static let rate = SettingsView.rowReport("Rate Malinois", .init(words: ""))
    private static let help = SettingsView.rowReport("Help & feedback", .init(words: ""))

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem279Rate")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Whatever this iPhone has of Pro, the row is the last, with no value and no warning, and a tap asks iOS once for the
    /// review page and for nothing else. Red: no such row.
    func testTheLastRowOpensTheReviewPageWithAndWithoutPro() throws {
        for status in [ProEntitlements.Status.earlyAccess, .trial, .free, .pro] {
            var opened: [URL] = []
            let (shown, frames) = try shownOnScreen(overview(SettingsReadings(), status: status) { opened.append($0) },
                                                    in: CGSize(width: 402, height: 1_200), then: { recorder in
                recorder.actions[SettingsView.rateAction]?()
                return false
            })
            XCTAssertTrue(shown.contains(Self.rate), "\(status): \(shown)")
            XCTAssertEqual(opened, [AppLinks.review], "\(status)")
            let rows = frames.filter { shown.contains($0.key) && $0.key.hasPrefix("Row: ") }
            XCTAssertEqual(rows.max { $0.value.minY < $1.value.minY }?.key, Self.rate, "\(status): the last: \(rows)")
        }
        XCTAssertEqual(SettingsView.rateHint, "Opens the App Store and closes Settings.", "VoiceOver's, after the row's name")
    }

    /// Under Guided Access the row is not there and the others are; when Guided Access ends with Settings open, it comes.
    /// Red: it never does.
    func testUnderGuidedAccessItIsNotShown() throws {
        let readings = SettingsReadings()
        readings.guidedAccess = true
        var under: [String] = [], pressable = true
        let after = try shownOnScreen(overview(readings) { _ in }, in: CGSize(width: 402, height: 1_200), then: { recorder in
            under = recorder.shown
            pressable = recorder.actions[SettingsView.rateAction] != nil
            readings.guidedAccess = false   // as Settings reads it when iOS says that Guided Access ended
            return true
        }).shown
        XCTAssertTrue(under.contains(Self.help), "a control: \(under)")
        XCTAssertFalse(under.contains(Self.rate), "\(under)")
        XCTAssertFalse(pressable, "nor anything to press")
        XCTAssertTrue(after.contains(Self.rate), "once it has ended: \(after)")
    }

    // MARK: - Helpers

    /// Settings' overview alone, with what iOS says in `readings`; `opened` gets each address it asks iOS to open.
    private func overview(_ readings: SettingsReadings, status: ProEntitlements.Status = .trial,
                          opened: @escaping (URL) -> Void) -> some View {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: status)
        let cloud = CloudExfiltrator()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return NavigationStack { SettingsOverview(path: .constant([])) }
            .environmentObject(settings).environmentObject(cloud).environmentObject(entitlements)
            .environmentObject(engine).environmentObject(readings)
            .environment(\.openURL, OpenURLAction { url in
                opened(url)
                return .handled
            })
    }
}
