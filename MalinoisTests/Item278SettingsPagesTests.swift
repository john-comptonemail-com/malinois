//
//  Item278SettingsPagesTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 1: the tests that lay out Settings say which of its pages they mean, and fail when that page is not
//  the one on screen (docs/design/1.17/settings/design.md). Four of them check that a text is absent; on another page it is
//  always absent, so without this they would pass there without looking. Written before the fix, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsPagesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Pages")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A screen that shows the marks of `pages` and nothing else.
    private struct Marks: View {
        let pages: [SettingsPage]

        var body: some View {
            VStack {
                MainActorForEach(pages, id: \.self) { page in Text(page.rawValue).reportedFact(page.mark) }
            }
        }
    }

    /// Every page but `page`.
    private func others(than page: SettingsPage) -> [SettingsPage] { SettingsPage.allCases.filter { $0 != page } }

    /// Settings, asked for each of its pages, shows that page. Red: no page says that it is on screen.
    func testSettingsShowsEachPageAskedFor() throws {
        for page in SettingsPage.allCases {
            let shown = try settingsShownOnScreen(page)
            XCTAssertTrue(shown.contains(page.mark), "\(page): \(shown)")
        }
    }

    /// The shared helper, asked for one page and given another, fails instead of answering with the wrong page's texts:
    /// here with every page on screen but the one asked for, and with none. Red: it answered.
    func testTheSharedHelperRefusesAnotherPage() throws {
        for page in SettingsPage.allCases {
            let another = Marks(pages: others(than: page))
            XCTAssertThrowsError(try shownOnSettingsPage(page, on: another), "\(page), another page on screen") { error in
                let refused = error as? SettingsPageNotShown
                XCTAssertEqual(refused?.page, page, "\(error)")
                XCTAssertEqual(refused?.shown.count, SettingsPage.allCases.count - 1, "a control, the others shown: \(error)")
            }
        }
        XCTAssertThrowsError(try shownOnSettingsPage(.iCloud, on: Marks(pages: [])), "no page on screen")
    }

    /// The same for a test that lays Settings out itself and opens a page there. Red: it went on.
    func testOpeningAPageRefusesAnotherPage() async {
        for page in SettingsPage.allCases {
            let recorder = OnScreenRecorder()
            others(than: page).forEach { recorder.appeared($0.mark) }
            do {
                try await openSettingsPage(page, in: recorder, timeout: .milliseconds(50))
                XCTFail("\(page): went on with another page on screen")
            } catch {
                XCTAssertEqual((error as? SettingsPageNotShown)?.page, page, "\(error)")
            }
        }
    }

    /// Opening a page waits for it to come on screen. Red: it did not wait.
    func testOpeningAPageWaitsForIt() async throws {
        let recorder = OnScreenRecorder()
        let page = SettingsPage.iCloud
        let coming = Task {
            try await Task.sleep(for: .milliseconds(100))
            recorder.appeared(page.mark)
        }
        defer { coming.cancel() }
        try await openSettingsPage(page, in: recorder)
        XCTAssertTrue(recorder.shown.contains(page.mark), "it went on before the page was on screen")
    }

    /// A row is pressed once it has stood for a moment, and once only. Pressed in the instant Settings comes up, sooner than any
    /// finger, a page opened and Settings was then found on its overview again. Red: pressed at first sight.
    func testOpeningAPageWaitsForItsRowToStand() async throws {
        let recorder = OnScreenRecorder(), presses = Presses()
        let page = SettingsPage.iCloud, offered = ContinuousClock.now
        recorder.offered(page.openAction) {
            presses.after.append(ContinuousClock.now - offered)
            guard presses.after.count == 1 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                recorder.appeared(page.mark)
            }
        }
        try await openSettingsPage(page, in: recorder)
        XCTAssertEqual(presses.after.count, 1, "pressed once: \(presses.after)")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(presses.after.first), .milliseconds(90), "it had stood for a moment")
    }

    /// When a row was pressed, counted from its being offered.
    @MainActor
    private final class Presses { var after: [Duration] = [] }
}
