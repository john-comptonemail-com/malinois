//
//  Item278SettingsPartsTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 4: each part of Settings' form is a view of its own, in a file of its own, so that step 5 can put it
//  on a page of its own. Nothing the owner sees changes: the tests of what Settings shows and does are the check of that,
//  and they run as they were. Written before the change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

/// `page` of Settings, alone: neither the overview nor Settings itself around it.
struct SettingsPartAlone: View {
    let page: SettingsPage

    var body: some View {
        SettingsPageForm(page: page, changingPIN: .constant(false)).reportedSettingsPage(page)
    }
}

@MainActor
final class Item278SettingsPartsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Parts")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Each part, laid out in a form with nothing else, is the page it will be, and no other. Red: no part stood alone.
    func testEachPartStandsAloneAsItsPage() throws {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let cloud = CloudExfiltrator()
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        let pages = SettingsPage.allCases.filter { $0 != .overview }
        for page in pages {
            let shown = try shownOnSettingsPage(page, on: SettingsPartAlone(page: page)
                .environmentObject(settings).environmentObject(cloud)
                .environmentObject(entitlements).environmentObject(engine)
                .environmentObject(store).environmentObject(SettingsReadings()))
            XCTAssertEqual(pages.filter { shown.contains($0.mark) }, [page], "\(shown)")
        }
    }
}
