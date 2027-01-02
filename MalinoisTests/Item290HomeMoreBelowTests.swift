//
//  Item290HomeMoreBelowTests.swift
//  MalinoisTests
//
//  Home's notices stand under ARM, and while they end below the screen's edge a line says "More below" (docs/design/1.18/more-below.md; ADR 0125). On the real
//  Home, with a night's entries in the log and up to four notices. Written before the change, red at that commit unless marked a guard.
//

import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item290HomeMoreBelowTests: XCTestCase {
    /// An iPhone 17 Pro.
    private static let ordinary = CGSize(width: 402, height: 874)

    /// A window in which Home has the room that it has on an iPhone SE: 453 points between the wordmark and its two buttons at the ordinary text size with news in the log,
    /// measured on one in the Simulator. One as high as the SE's screen has about 40 less, since it stands under the status bar of the larger iPhone that runs the test.
    private func anSE() throws -> CGSize {
        let screen = CGSize(width: 375, height: 667)
        return CGSize(width: 375, height: 667 + 453 - (try look(phone(after: .anEventAndARestart, notices: 0), screen, .large)).seen.height)
    }

    /// The class's own folder, each phone's in it. XCTest's set-up and tear-down aren't on the main actor by their type.
    nonisolated(unsafe) private var folder: URL?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290HomeMoreBelow")
        folder = EventStore.rootOverrideForTesting
        NotificationPermission.statusForTesting = { .authorized }
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        AppSettings.noteResetSeen()
        EventStore.rootOverrideForTesting = folder
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The smallest iPhone after a night with an event and a restart, and four notices: what the log says stands above ARM, whole and in sight, and "More below" is
    /// there and covers neither. A tap leads to the end of the last notice, and the line is gone. Where the log's lines leave ARM less than 150 points they stand under it: at
    /// the larger text size so it is once their times have the day's name, as for the first minutes after midnight, where this test failed once (2026-12-30, 00:10).
    /// Red: the notices stood above ARM and pushed it off the screen.
    func testWhatIsBelowTheEdgeIsSaidAndATapLeadsToIt() throws {
        let small = try anSE()
        var under = 0
        for (text, daysAgo) in [(DynamicTypeSize.large, 0.0), (.xxxLarge, 0), (.large, 1), (.xxxLarge, 1)] {
            let phone = phone(after: .anEventAndARestart, notices: 4, daysAgo: daysAgo)
            let before = try look(phone, small, text), above = before.lines.maxY < before.arm.minY
            XCTAssertTrue(before.saysMore, "\(text), \(daysAgo) days ago: \(before.shown)")
            let status = (above ? before.lines.minY - HomeMiddleLayout.lineGap : before.arm.minY - HomeMiddleLayout.gap) - before.seen.minY
            // As `HomeMiddleLayout` reckons it: the status, the lines, the gaps, and what is left for ARM.
            let left = before.seen.height - status - HomeMiddleLayout.gap - before.lines.height - HomeMiddleLayout.lineGap
            XCTAssertEqual(above, left >= HomeMiddleLayout.smallestARM, "\(text), \(daysAgo) days ago: what happened stands above ARM where \(left) points are left for it")
            if !above { under += 1 }
            XCTAssertGreaterThanOrEqual(before.lines.minY, before.seen.minY, "\(text): and in sight")
            XCTAssertLessThanOrEqual(before.arm.maxY, before.seen.maxY - HomeMoreBelow.height + 0.5, "\(text): ARM whole, and nothing over it")
            XCTAssertGreaterThan(before.end, before.seen.maxY + 1, "\(text): a control, a notice ends below the edge")
            let after = try look(phone, small, text, tapped: true)
            XCTAssertFalse(after.saysMore, "\(text): the line goes: \(after.shown)")
            XCTAssertLessThanOrEqual(after.end, after.seen.maxY + 1, "\(text): the last notice is whole")
            XCTAssertGreaterThan(after.end, after.seen.maxY - HomeMoreBelow.height, "\(text): and at the edge, not past it")
        }
        XCTAssertGreaterThan(under, 0, "a control: both places came up")
        XCTAssertLessThan(under, 3, "a control: at the ordinary text size it stands above ARM")
    }

    /// On both iPhones, at three text sizes, with no notice up to four: the line is there where what stands under ARM ends below the edge, and only there. Test sensors
    /// alone below the edge never brings it. Where the lines stand above ARM, ARM is whole above the line. Red: there was no line.
    func testTheLineIsThereWhereSomethingEndsBelowTheEdgeAndOnlyThere() throws {
        var said = 0, onlyTestSensors = 0
        for size in [try anSE(), Self.ordinary] { for text in [DynamicTypeSize.large, .xxxLarge, .accessibility3] { for night in [Night.none, .anEventAndARestart] {
        for notices in [0, 1, 2, 4] {
            let home = try look(phone(after: night, notices: notices), size, text), state = "\(size.width), \(text), \(night), \(notices) notices"
            XCTAssertEqual(home.saysMore, home.end > home.seen.maxY + 1, "\(state): it ends at \(home.end), the edge is \(home.seen.maxY)")
            if home.saysMore { said += 1 } else if home.whole.maxY > home.seen.maxY + 1 { onlyTestSensors += 1 }
            guard night != .none, home.lines.maxY < home.arm.minY else { continue }
            XCTAssertLessThanOrEqual(home.arm.maxY, home.seen.maxY - (home.saysMore ? HomeMoreBelow.height : 0) + 0.5, "\(state): ARM whole")
            XCTAssertGreaterThan(home.arm.height, HomeMiddleLayout.smallestARM - HomeMoreBelow.height - 0.5, "\(state): and large enough to hit")
        } } } }
        XCTAssertGreaterThan(said, 5, "a control: it was there")
        XCTAssertGreaterThan(onlyTestSensors, 0, "a control: Test sensors alone was below the edge")
    }

    /// The log is read and a notice stands under ARM, on the smallest iPhone at the largest text size: with no line to tell ARM leaves "More below" its room too. Red: it lay
    /// over the lower 34 points of ARM (found in 1.18's second look at the join).
    func testWithNoLineToTellARMIsWholeAboveIt() throws {
        let home = try look(phone(after: .none, notices: 1), anSE(), .accessibility5)
        XCTAssertTrue(home.saysMore, "a control: \(home.shown)")
        XCTAssertLessThanOrEqual(home.arm.maxY, home.seen.maxY - HomeMoreBelow.height + 0.5, "ARM is whole, and nothing lies over it")
        XCTAssertGreaterThan(home.arm.height, HomeMiddleLayout.smallestARM - HomeMoreBelow.height - 0.5, "and large enough to hit")
    }

    /// The first disarm's card with "Notifications are off" beside it, on an ordinary iPhone: its sentence is whole. Red: "Your first armed session is over. The Event
    /// Log…", since the group of notices was given the exact height that it had asked for.
    func testTheFirstSessionsCardIsWhole() async throws {
        NotificationPermission.statusForTesting = { .denied }
        OnboardingState.hasDisarmedOnce = true
        OnboardingState.firstSessionCardDismissed = false
        for text in [DynamicTypeSize.large, .xxxLarge] { for size in [CGSize(width: 375, height: 667), Self.ordinary] {
            let phone = phone(after: .anEvent, notices: 0)
            await phone.engine.refreshNotificationHealth()
            XCTAssertNotNil(phone.engine.notificationNotice, "a control: notifications are off")
            let home = try look(phone, size, text), card = try XCTUnwrap(home.frames[FirstSessionCard.text], "\(size.width), \(text): the card: \(home.shown)")
            let sentence = Text(FirstSessionCard.text).font(.subheadline).multilineTextAlignment(.center).dynamicTypeSize(text)
            let whole = UIHostingController(rootView: sentence).sizeThatFits(in: CGSize(width: card.width + 0.5, height: 10_000)).height
            XCTAssertEqual(card.height, whole, accuracy: 1, "\(size.width), \(text): the card's sentence")
        } }
    }

    // MARK: - Helpers

    private enum Night { case none, anEvent, anEventAndARestart }

    @MainActor
    private struct Look {
        let shown: [String], frames: [String: CGRect]
        let lines, arm, notices, seen, whole: CGRect
        var saysMore: Bool { shown.contains(HomeMoreBelow.words) }
        /// Where the last of ARM and what stands under it ends, Test sensors aside.
        var end: CGFloat { max(arm.maxY, lines.maxY, notices.height > 0.5 ? notices.maxY : 0) }
    }

    private func look(_ phone: Item290ArmedPhone, _ size: CGSize, _ text: DynamicTypeSize, tapped: Bool = false) throws -> Look {
        let home = HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.engine.cloud)
            .environmentObject(phone.store).environmentObject(CameraController()).environment(\.dynamicTypeSize, text)
        let (shown, frames) = try shownOnScreen(home, in: size) { recorder in
            guard tapped else { return false }
            XCTAssertNotNil(recorder.actions[HomeMoreBelow.words], "\(text): the line to tap: \(recorder.shown)")
            recorder.actions[HomeMoreBelow.words]?()
            return true
        }
        func frame(_ key: String) throws -> CGRect { try XCTUnwrap(frames[key], "\(size.width), \(text): \(key): \(shown)") }
        return Look(shown: shown, frames: frames, lines: frames[HomeAfterDisarmLines.frame] ?? .zero, arm: try frame(HomeView.armFrame),
                    notices: try frame(HomeView.noticesFrame), seen: try frame(HomeView.seenFrame), whole: try frame(HomeView.middlePartFrame))
    }

    /// A phone of its own whose log tells of `night`, disarmed since, with that many notices on Home.
    private func phone(after night: Night, notices: Int, daysAgo: Double = 0) -> Item290ArmedPhone {
        EventStore.rootOverrideForTesting = folder?.appendingPathComponent(UUID().uuidString)   // else its log would go on with the one before
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }, store = phone.store, morning = Date().addingTimeInterval(-600 - daysAgo * 86_400)
        store.completeRestore()
        phone.engine.simulateConnectivityForTesting(online: true)
        AppSettings.noteResetSeen()
        func add(_ kind: String?, at time: Date, _ session: UUID, id: UUID = UUID()) {
            var entry = Event(id: id, startDate: time, endDate: time, triggeredSensors: kind == nil ? [.motion, .touch] : [], cloudSyncState: .localOnly,
                              stateChange: kind)
            entry.armedSession = session.uuidString
            store.add(entry)
        }
        if night != .none {
            var session = UUID()
            add("armed", at: morning.addingTimeInterval(-30_000), session, id: session)
            add(nil, at: morning.addingTimeInterval(-16_000), session)
            if night == .anEventAndARestart {
                var stop = Event(startDate: morning.addingTimeInterval(-13_000), endDate: morning.addingTimeInterval(-12_800), triggeredSensors: [],
                                 cloudSyncState: .localOnly, interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
                stop.armedSession = session.uuidString
                store.add(stop)
                session = UUID()
                add("armed", at: morning.addingTimeInterval(-60), session, id: session)
            }
            add("disarmed", at: morning, session)
        }
        if notices > 0 { phone.engine.simulateConnectivityForTesting(online: false) }
        if notices > 1 { store.noteTheSigner(waitsForAKey: true, change: 1) }
        if notices > 2 { UserDefaults.standard.set(true, forKey: "com.malinois.recovery.settingsResetUnseen") }
        if notices > 3 { phone.settings.enabledSensors = [] }
        return phone
    }
}
