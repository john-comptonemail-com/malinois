//
//  Item290OpenScreensTests.swift
//  MalinoisTests
//
//  The Event Log and Settings close by themselves after a minute without a touch, and an entry that comes while the log is open is read only once
//  somebody touches the list (ADR 0149). Through the real Home in a window, with the minute set to a second and a half. Written before the change, red at that
//  commit unless marked a guard.
//

import AVKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290OpenScreensTests: XCTestCase {
    private static let minute: TimeInterval = 1.5

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OpenScreens")
        MainActor.assumeIsolated { KeychainService.wipeStalePINData() }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            KeychainService.wipeStalePINData()
            KeychainService.resetAttempts()
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - What closes

    /// The Event Log, left alone: Home after the minute and not before, and the next opening asks for the PIN. Red: it stays open.
    func testTheEventLogClosesAfterAMinuteWithoutATouch() async throws {
        let home = try home()
        defer { home.close() }
        let opened = try await home.open(.log)
        let gone = await home.settles { !home.logIsOpen }
        XCTAssertTrue(gone, "the log is still open")
        XCTAssertGreaterThan(opened.duration(to: .now), .seconds(Self.minute - 0.1), "it went too early")
        try await home.press(HomeView.eventLogAction)
        let asks = await home.settles { home.screen.recorder.shown.contains(HomeView.Gate.log.prompt) }
        XCTAssertTrue(asks, "the PIN is asked for again: \(home.screen.recorder.shown)")
        XCTAssertFalse(home.logIsOpen)
    }

    /// An event opened from the log goes with it, to Home and not one step back. Red: it stays open.
    func testAnEventOpenInTheLogGoesToo() async throws {
        let home = try home([Self.trip()])
        defer { home.close() }
        try await home.open(.log)
        try await home.openTheFirstEvent()
        let gone = await home.settles { !home.logIsOpen && !home.eventIsOpen }
        XCTAssertTrue(gone, "still there: \(home.screen.recorder.shown)")
    }

    /// Settings on one of its pages: closed, the change that was made is kept and has its entry. Red: it stays open.
    func testSettingsClosesAndKeepsWhatWasChanged() async throws {
        let home = try home()
        defer { home.close() }
        home.engine.recordProtectionChanges()   // what is set now
        try await home.open(.settings)
        try await home.press(SettingsPage.tripwires.openAction)
        home.settings.enabledSensors.formSymmetricDifference([.audio])
        let gone = await home.settles { home.screen.host.presentedViewController == nil }
        XCTAssertTrue(gone, "Settings is still open")
        let written = await home.settles { home.store.events.contains { Event.isProtectionChangeKind($0.stateChange ?? "") } }
        XCTAssertTrue(written, "\(home.store.events.map(\.stateChange))")
    }

    /// "Create a PIN", behind the current PIN, with one new PIN typed: closed, and the old PIN still fits. Red: it stays open, and whoever comes by can set a PIN
    /// of their own.
    func testTheChangeOfThePINGoesAndTheOldPINFits() async throws {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"))
        let home = try home()
        defer { home.close() }
        try await home.open(.settings)
        try await home.press(SettingsPage.security.openAction)
        try await home.press(SettingsView.changePINAction)
        for pin in ["2468", "1357"] {   // the current one, then the first step of a new one
            try await home.type(pin)
            home.touch()
        }
        let gone = await home.settles { home.screen.host.presentedViewController == nil }
        XCTAssertTrue(gone, "still open: \(home.screen.recorder.shown)")
        XCTAssertTrue(KeychainService.verify("2468"), "the old PIN")
    }

    /// Test sensors is watched without touching the iPhone. A guard.
    func testTestSensorsStaysOpen() async throws {
        let home = try home()
        defer { home.close() }
        try await home.open(.test)
        try await Task.sleep(for: .seconds(Self.minute + 1))
        XCTAssertNotNil(home.screen.host.presentedViewController, "it closed")
    }

    // MARK: - What keeps it open

    /// A finger anywhere in Malinois, a step of VoiceOver, a changed setting: each begins the whole minute anew. Red: nothing closes at all.
    func testEachSignOfSomebodyBeginsTheMinuteAnew() async throws {
        for sign in ["a touch", "VoiceOver", "a setting"] {
            let home = try home()
            let opened = try await home.open(sign == "a setting" ? .settings : .log)
            for _ in 0..<4 {   // four signs, the last one after more than a minute and a half
                try await Task.sleep(for: .seconds(Self.minute * 0.4))
                switch sign {
                case "a touch": home.touch()
                case "VoiceOver": NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil)
                default: home.settings.enabledSensors.formSymmetricDifference([.audio])
                }
            }
            let gone = await home.settles { !home.isOpen }
            XCTAssertTrue(gone, "\(sign): still open")
            XCTAssertGreaterThan(opened.duration(to: .now), .seconds(Self.minute * 2.5), "\(sign): it did not count")
            home.close()
        }
    }

    /// A finger that comes down, one that moves and one that is lifted: each part of a touch begins the minute anew, or a slow scroll would end under the finger.
    /// Red: nothing closes at all.
    func testEachPartOfATouchCounts() async {
        for part in ["down", "moved", "lifted"] {
            let rest = ScreenRest(), finger = EveryTouchRecognizer(rest)
            var closed: ContinuousClock.Instant?
            rest.begin(limit: 0.8) { closed = .now }
            try? await Task.sleep(for: .seconds(0.4))
            let sign = ContinuousClock.now
            switch part {
            case "down": finger.touchesBegan([], with: UIEvent())
            case "moved": finger.touchesMoved([], with: UIEvent())
            default: finger.touchesEnded([], with: UIEvent())
            }
            let gone = await settles { closed != nil }
            XCTAssertTrue(gone, "\(part): it never closed")
            XCTAssertGreaterThan(sign.duration(to: closed ?? sign), .seconds(0.75), "\(part): it did not count")
        }
    }

    /// What holds it, holds it for as long as it lasts, and a whole minute begins at its end. Red: nothing closes at all.
    func testAHoldLastsAndAMinuteBeginsAtItsEnd() async {
        let rest = ScreenRest(), clip = UUID(), share = UUID()
        var closed: ContinuousClock.Instant?
        rest.begin(limit: 0.4) { closed = .now }
        rest.hold(clip, true)
        rest.hold(share, true)
        try? await Task.sleep(for: .seconds(1))
        rest.hold(clip, false)
        try? await Task.sleep(for: .seconds(0.5))   // the end falls between two looks of the wait, one each 0.4 s
        XCTAssertNil(closed, "one still holds it")
        let end = ContinuousClock.now
        rest.hold(share, false)
        rest.hold(share, false)   // a view that goes says it once more
        let gone = await settles { closed != nil }
        XCTAssertTrue(gone, "and no longer")
        XCTAssertGreaterThan(end.duration(to: closed ?? end), .seconds(0.35), "a whole minute after the last one")
    }

    /// It closes once, not after it was closed by hand, and what held the screen before does not hold the next. Red: nothing closes at all.
    func testWhatWasClosedByHandIsNotClosedAgain() async {
        let rest = ScreenRest()
        var closes = 0
        rest.begin(limit: 0.2) { closes += 1 }
        rest.hold(UUID(), true)
        rest.end()
        try? await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(closes, 0, "closed by hand")
        rest.begin(limit: 0.2) { closes += 1 }
        let gone = await settles { closes > 0 }
        XCTAssertTrue(gone, "the next one closes")
        try? await Task.sleep(for: .seconds(0.4))
        XCTAssertEqual(closes, 1)
    }

    /// The clip of an event's screen holds the log while it runs, and not once it is paused. Red: a clip holds nothing.
    func testAClipHoldsWhileItRuns() async throws {
        let clip = FileManager.default.temporaryDirectory.appendingPathComponent("Item290-\(UUID().uuidString).mov")
        try await EventTests.playableClip(at: clip, frames: 60)
        defer { try? FileManager.default.removeItem(at: clip) }
        let rest = ScreenRest()
        var closed = false
        let screen = try Screen(EvidenceMediaView(url: clip, fallbackThumbnail: nil).environment(\.screenRest, rest))
        defer { screen.close() }
        let ready = await settles { screen.player != nil }
        XCTAssertTrue(ready, "a control: the clip's player")
        rest.begin(limit: 0.6) { closed = true }   // the log is open before a clip in it can run
        screen.player?.actionAtItemEnd = .none
        screen.player?.play()
        let runs = await settles { rest.somebodyIsThere(); return screen.player?.timeControlStatus == .playing }
        XCTAssertTrue(runs, "a control: it runs")
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertFalse(closed, "it closed over a clip that runs")
        screen.player?.pause()
        let gone = await settles { closed }
        XCTAssertTrue(gone, "a clip that is paused holds nothing")
    }

    /// A clip that runs in full screen: its event's screen has disappeared under it, and the clip holds the log all the same. Paused there it doesn't. Where the screen
    /// itself is left while the clip runs, nothing holds. Red: a clip holds nothing.
    func testAClipInFullScreenHoldsTooAndOneThatWasLeftDoesNot() async throws {
        let clip = FileManager.default.temporaryDirectory.appendingPathComponent("Item290-\(UUID().uuidString).mov")
        try await EventTests.playableClip(at: clip, frames: 60)
        defer { try? FileManager.default.removeItem(at: clip) }
        for covered in [true, false] {
            let rest = ScreenRest(), shows = Shows()
            var closed = false
            let screen = try Screen(OneOrNone(shows: shows) { EvidenceMediaView(url: clip, fallbackThumbnail: nil).onDisappear { shows.gone += 1 } }
                .environment(\.screenRest, rest))
            defer { screen.close() }
            let ready = await settles { screen.player != nil }
            XCTAssertTrue(ready, "a control: the clip's player")
            let player = try XCTUnwrap(screen.player)
            player.actionAtItemEnd = .none
            rest.begin(limit: 0.6) { closed = true }
            player.play()
            let runs = await settles { rest.somebodyIsThere(); return player.timeControlStatus == .playing }
            XCTAssertTrue(runs, "a control: it runs")
            if covered {
                let over = UIViewController()
                over.modalPresentationStyle = .fullScreen
                screen.host.present(over, animated: false)
            } else {
                shows.it = false
            }
            let gone = await settles { shows.gone == 1 }
            XCTAssertTrue(gone, "a control: its screen has disappeared")
            if covered {
                try await Task.sleep(for: .seconds(1.5))
                XCTAssertFalse(closed, "it closed over a clip that runs in full screen")
                player.pause()
            }
            let closes = await settles { closed }
            XCTAssertTrue(closes, covered ? "a clip that is paused there holds nothing" : "a clip whose screen was left holds nothing")
        }
    }

    /// What covers the whole screen takes Home itself out of the window, a clip in full screen or a PIN pad: a finger there counts all the same. And what iOS put over
    /// the log goes with it, where SwiftUI takes only its own sheets along: a clip or a confirmation stood over Home for whoever came by. Red: nothing closes at all.
    func testWhatCoversTheLogHearsAFingerAndGoesWithTheLog() async throws {
        for fullScreen in [true, false] {
            let home = try home(), state = fullScreen ? "in full screen" : "a confirmation"
            try await home.open(.log)
            let over = fullScreen ? UIViewController() : UIAlertController(title: "Delete?", message: nil, preferredStyle: .actionSheet)
            if fullScreen { over.modalPresentationStyle = .fullScreen }
            home.screen.host.present(over, animated: false)
            for _ in 0..<4 {
                try await Task.sleep(for: .seconds(Self.minute * 0.4))
                home.touch()
            }
            XCTAssertNotNil(home.screen.host.presentedViewController, "\(state): it went under a finger")
            let gone = await home.settles { home.screen.host.presentedViewController == nil && !home.logIsOpen && home.homeIsThere }
            XCTAssertTrue(gone, "\(state): still there")
            home.close()
        }
    }

    /// Share's sheet holds an event's screen until it has gone, and a download from iCloud until its answer is there: what it came to is said on that screen and nowhere
    /// else. Red: nothing closes at all.
    func testShareAndADownloadHoldAnEventsScreen() async throws {
        let at = Date(), engine = engine()
        let event = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "iPhone Air", cloudRevision: 2,
                          cloudMediaManifest: ["front"])
        engine.eventStore.merge([event])
        let screen = try alone(EventDetailView(event: event), engine)
        defer { screen.close() }
        try await holds("Share", screen, begin: { screen.recorder.actions["Share evidence"] }, underWay: { screen.host.presentedViewController != nil },
                        end: { screen.host.dismiss(animated: false) })
        var answer: CheckedContinuation<CloudExfiltrator.FullMediaFetch?, Never>?
        engine.fullMediaFetchForTesting = { _, _ in await withCheckedContinuation { answer = $0 } }
        try await holds("a download", screen, begin: { screen.recorder.actions["Download full evidence from iCloud"] }, underWay: { answer != nil },
                        end: { answer?.resume(returning: nil) })
    }

    /// Share of a set-aside log, whose ZIP can take a while to make, holds its screen until the sheet has gone. Red: nothing closes at all.
    func testShareOfASetAsideLogHoldsItsScreen() async throws {
        let engine = engine(), file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([Self.trip()]).write(to: file)
        engine.eventStore.refreshSetAsideLogs()
        let screen = try alone(SetAsideLogView(log: SetAsideLog(url: file)), engine)
        defer { screen.close() }
        try await holds("its Share", screen, begin: { screen.recorder.actions[SetAsideLogView.shareAction] }, underWay: { screen.host.presentedViewController != nil },
                        end: { screen.host.dismiss(animated: false) })
    }

    /// A set-aside log whose photos can't be looked for isn't shared, and its screen says so, above everything that scrolls: Delete is the next button (118W2-1). The next
    /// Share that goes takes the line away. Red: a sheet with a ZIP that lacks them; and where no ZIP could be made, not a word.
    func testASetAsideLogThatCannotBeSharedSaysSo() async throws {
        let engine = engine(), fm = FileManager.default, media = engine.eventStore.mediaDirectory
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([Self.trip()]).write(to: file)
        engine.eventStore.refreshSetAsideLogs()
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        let screen = try alone(SetAsideLogView(log: SetAsideLog(url: file)), engine)
        defer { screen.close() }
        let offered = await settles { screen.recorder.actions[SetAsideLogView.shareAction] != nil }
        XCTAssertTrue(offered, "a control: Share")
        XCTAssertFalse(screen.recorder.shown.contains(SetAsideLogWords.notShared))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: media.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: media.path) }
        screen.recorder.actions[SetAsideLogView.shareAction]?()
        let said = await settles { screen.recorder.shown.contains(SetAsideLogWords.notShared) }
        XCTAssertTrue(said, "\(screen.recorder.shown)")
        XCTAssertNil(screen.host.presentedViewController, "and no sheet")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: media.path)
        let isBack = await settles { screen.recorder.actions[SetAsideLogView.shareAction] != nil }   // a wheel stands in its place while it works
        XCTAssertTrue(isBack, "a control: Share is there again")
        screen.recorder.actions[SetAsideLogView.shareAction]?()
        let shared = await settles { screen.host.presentedViewController != nil }
        XCTAssertTrue(shared, "readable again: the sheet")
        XCTAssertFalse(screen.recorder.shown.contains(SetAsideLogWords.notShared), "and the line is gone")
        screen.host.dismiss(animated: false)
        XCTAssertEqual(SetAsideLogWords.notShared, "This log couldn't be shared. Try again before you delete it.", "the developer's word, 2026-12-30")
    }

    /// Before its sheet is there, Share waits for the signer where a write of the log is still to be compared: that can take as long as Apple takes to certify a new key.
    /// The screen stays meanwhile, and the sheet comes. A guard.
    func testShareHoldsAnEventsScreenBeforeItsSheetIsThere() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item290-\(UUID().uuidString)"), at = Date()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name)), keys = FakeKeyService(chain: try TestAttestationChain())
        let list = TestKeyList(), event = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
        func signer() -> EvidenceSigner { EvidenceSigner(file: file, keys: keys, mediaDirectory: folder, app: "1.18 (1)", retryAfter: 0, keyList: list) }
        let first = signer()
        await first.certifyIfNeeded(records: [])
        await first.logWritten(generation: 1, events: [event])
        let relaunched = signer()
        list.failNextReads(1)
        await relaunched.logWritten(generation: 1, events: [event])   // the Keychain can't be read yet: compared at the next question
        let engine = engine(), turn = Turn()
        engine.eventStore.add(event)
        let exporter = EvidenceExporter(signer: relaunched, mediaDirectory: folder, temporaryDirectory: folder.appendingPathComponent("tmp"))
        let screen = try alone(EventDetailView(event: event).environment(\.evidenceExporter, exporter), engine)
        defer { screen.close() }
        let signing = Task { await relaunched.whileSigningHeld(mediaOf: event.id) { _ in await turn.wait() } }
        let held = await settles { turn.isHeld }
        XCTAssertTrue(held, "a control: the signer is busy")
        try await staysUntilTheSheet(screen, press: "Share evidence") { turn.end() }
        await signing.value
    }

    /// The same while a set-aside log's ZIP is made. A guard.
    func testTheMakingOfASetAsideLogsZIPHoldsItsScreen() async throws {
        let engine = engine(), turn = Turn(), file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([Self.trip()]).write(to: file)
        engine.eventStore.refreshSetAsideLogs()
        SetAsideLogView.beforeTheZIPForTesting = { await turn.wait() }
        defer { SetAsideLogView.beforeTheZIPForTesting = nil }
        let screen = try alone(SetAsideLogView(log: SetAsideLog(url: file)), engine)
        defer { screen.close() }
        try await staysUntilTheSheet(screen, press: SetAsideLogView.shareAction) { turn.end() }
    }

    /// A change that iCloud or iOS has not answered yet holds Settings: what it came to is said there. Red: nothing closes at all.
    func testAChangeUnderWayHoldsSettings() async throws {
        var answer: CheckedContinuation<Void, Never>?
        NotificationPermission.statusForTesting = { .notDetermined }
        NotificationPermission.requestForTesting = { @MainActor in await withCheckedContinuation { answer = $0 } }
        defer { (NotificationPermission.statusForTesting, NotificationPermission.requestForTesting) = (nil, nil) }
        let engine = engine(), screen = try alone(SettingsView(), engine)
        defer { screen.close() }
        try await holds("a change", screen, begin: { { engine.startAlertsChange(true) } }, underWay: { answer != nil }, end: { answer?.resume() })
        let answered = await settles { engine.settingsChanges.running.isEmpty }
        XCTAssertTrue(answered, "a control: nothing goes on into the next test")
    }

    /// Under Guided Access nothing asks iOS for notifications: it shows no question there, and nobody has seen that it answers before Guided Access has ended. So the
    /// alerts go on at once, without it. With Guided Access off the question comes first, as before (1.18's large review, G3-4). Red: the change waited for iOS's answer.
    func testUnderGuidedAccessTheAlertsGoOnWithoutTheQuestion() async throws {
        var answer: CheckedContinuation<Void, Never>?
        NotificationPermission.statusForTesting = { .notDetermined }
        NotificationPermission.requestForTesting = { @MainActor in await withCheckedContinuation { answer = $0 } }
        defer { (NotificationPermission.statusForTesting, NotificationPermission.requestForTesting, NotificationPermission.guidedAccessForTesting) = (nil, nil, nil) }
        for guidedAccess in [true, false] {
            NotificationPermission.guidedAccessForTesting = guidedAccess
            let engine = engine()
            engine.settings.notifyOtherDevices = false
            engine.startAlertsChange(true)
            let there = await settles { answer != nil || engine.settingsChanges.running.isEmpty }
            XCTAssertTrue(there, "a control: the change ended, or iOS is asked")
            XCTAssertEqual(answer == nil, guidedAccess, "asked only with Guided Access off, on: \(guidedAccess)")
            XCTAssertEqual(engine.settings.notifyOtherDevices, guidedAccess, "on at once, or once iOS has answered, on: \(guidedAccess)")
            answer?.resume()
            answer = nil
            let ended = await settles { engine.settingsChanges.running.isEmpty }
            XCTAssertTrue(ended && engine.settings.notifyOtherDevices, "on in the end, Guided Access on: \(guidedAccess)")
        }
    }

    /// Guided Access comes on while iOS is still being asked how the notifications stand: the question stays away, and comes at the next tap once Guided Access has ended.
    /// With it on from the start not even that is asked, so that nothing waits (1.18's second look, astra-118K-14). Red: iOS was asked under Guided Access.
    func testGuidedAccessThatComesOnMeanwhileKeepsTheQuestionBack() async {
        var asked = 0, looked = 0, look: CheckedContinuation<Void, Never>?
        NotificationPermission.statusForTesting = { @MainActor in
            looked += 1
            if looked == 1 { await withCheckedContinuation { look = $0 } }
            return .notDetermined
        }
        NotificationPermission.requestForTesting = { @MainActor in asked += 1 }
        defer { (NotificationPermission.statusForTesting, NotificationPermission.requestForTesting, NotificationPermission.guidedAccessForTesting) = (nil, nil, nil) }
        NotificationPermission.guidedAccessForTesting = false
        let tap = Task { await NotificationPermission.requestIfUndetermined() }
        let waits = await settles { look != nil }
        XCTAssertTrue(waits, "a control: iOS is being asked how they stand")
        NotificationPermission.guidedAccessForTesting = true
        look?.resume()
        await tap.value
        XCTAssertEqual(asked, 0, "Guided Access came on meanwhile")
        await NotificationPermission.requestIfUndetermined()
        XCTAssertEqual([looked, asked], [1, 0], "on from the start: nothing is asked")
        NotificationPermission.guidedAccessForTesting = false
        await NotificationPermission.requestIfUndetermined()
        XCTAssertEqual(asked, 1, "it has ended: the next tap asks")
    }

    // MARK: - An entry that comes while the log is open

    /// Nobody touches the list after it came: it is new on Home once the log has closed, by itself as by Back, which VoiceOver or a finger pressed: that finger is the last of
    /// the visit, and it wanted to go (1.18's full review, G-2). Red: the close counted it as read, and then the finger on Back.
    func testAnEntryThatNobodyTouchedPastStaysNew() async throws {
        for way in ["by itself", "Back by VoiceOver", "Back by a finger"] {
            let home = try home()
            try await home.open(.log)
            home.store.add(Self.trip())
            if way != "by itself" { try await home.press(HomeView.eventLogBack, byAFinger: way == "Back by a finger") }
            let gone = await home.settles { !home.logIsOpen }
            XCTAssertTrue(gone)
            XCTAssertEqual(home.store.newRecordCount, 1, way)
            home.close()
        }
    }

    /// The log opens and nobody touches it until it closes by itself: what was new stays new, and so does what Home says of a log set aside and of a journal that couldn't be
    /// read in full, and what the header said of entries that dropped out. The opening itself stays noted. One touch, Back, or Malinois leaving the screen, and all is read as
    /// before (1.18's full review, ruling 2). Red: the opening read everything, and then the header's word was said for good (astra-118R-1).
    func testALogThatNobodyTouchedReadsNothingAsItClosesByItself() async throws {
        let notices = ["com.malinois.recovery.logSetAsideUnread", "com.malinois.recovery.journalDamageUnseen"]
        defer { notices.forEach(UserDefaults.standard.removeObject(forKey:)) }
        for (way, isRead) in [("untouched", false), ("touched", true), ("Back by VoiceOver", true), ("Malinois leaves the screen", true)] {
            notices.forEach { UserDefaults.standard.set(true, forKey: $0) }
            let home = try home()
            let there = await home.settles { home.homeIsThere }
            XCTAssertTrue(there, "a control: Home, which shows both notices")
            home.store.homeCouldBeRead()   // and has been in front for a moment
            home.store.add(Self.trip())
            home.store.openings.anUnreadEntryDroppedOut()
            home.store.openings.anUnreadCopyDroppedOut()
            try await home.open(.log, touched: way == "touched")
            let said = await home.settles { home.screen.recorder.shown.contains("Unread entries dropped out") }
            XCTAssertTrue(said, "\(way): a control, the header")
            XCTAssertEqual(home.store.newRecordCount, 0, "\(way): a control, read for as long as it is open")
            if way == "Back by VoiceOver" { try await home.press(HomeView.eventLogBack, byAFinger: false) }
            if way == "Malinois leaves the screen" { NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil) }
            let gone = await home.settles { !home.logIsOpen }
            XCTAssertTrue(gone, way)
            XCTAssertEqual(home.store.newRecordCount, isRead ? 0 : 1, way)
            XCTAssertEqual(home.store.aLogSetAsideIsUnread, !isRead, "\(way): a log set aside")
            XCTAssertEqual(home.store.journalNotReadInFull, !isRead, "\(way): the journal")
            XCTAssertEqual(notices.map(UserDefaults.standard.bool(forKey:)), [!isRead, !isRead], "\(way): and after a restart")
            home.store.markAllSeen(opening: true)
            XCTAssertEqual([home.store.openings.visit?.unreadDropped, home.store.openings.visit?.unreadCopiesDropped], [!isRead, !isRead], "\(way): what dropped out")
            if case .at? = home.store.openings.visit?.last {} else { XCTFail("\(way): the opening is noted: \(String(describing: home.store.openings.visit))") }
            home.close()
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        }
    }

    /// Somebody touches the list with the entry in it: it is read then, and not only as the log closes. Its row still says "New" and the header still counts it, for
    /// this visit. Red: the close alone read it.
    func testATouchOfTheListReadsItAndItStaysNewForTheVisit() async throws {
        let home = try home(minute: 60)
        defer { home.close() }
        try await home.open(.log)
        home.store.add(Self.trip())
        let there = await home.settles { home.screen.recorder.shown.contains(EventRow.newWord) }
        XCTAssertTrue(there, "a control: the row says New")
        home.touch()
        XCTAssertEqual(home.store.newRecordCount, 0, "read at the touch")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(home.screen.recorder.shown.contains(EventRow.newWord), "its row: \(home.screen.recorder.shown)")
        XCTAssertEqual(home.store.openings.visit?.unseen.count, 1, "the header's count")
        try await home.press(HomeView.eventLogBack)
        let gone = await home.settles { !home.logIsOpen }
        XCTAssertTrue(gone)
        XCTAssertEqual(home.store.newRecordCount, 0)
        XCTAssertFalse(home.store.isNew(try XCTUnwrap(home.store.events.first)), "and no longer than the visit")
    }

    /// An entry comes under an event's own screen: a touch there reads nothing of the list. Red: the close counted it as read.
    func testATouchOfAnEventsScreenReadsNothing() async throws {
        let home = try home([Self.trip()])
        defer { home.close() }
        try await home.open(.log)
        try await home.openTheFirstEvent()
        home.store.add(Self.trip())
        home.touch()
        let gone = await home.settles { !home.logIsOpen && !home.eventIsOpen }   // the log alone says nothing: the event's screen covers it
        XCTAssertTrue(gone)
        XCTAssertEqual(home.store.newRecordCount, 1)
    }

    /// A step of VoiceOver keeps the log open and reads nothing: iOS can send it by itself as the list changes. Red: the close counted it as read.
    func testAStepOfVoiceOverReadsNothing() async throws {
        let home = try home()
        defer { home.close() }
        try await home.open(.log)
        home.store.add(Self.trip())
        NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil)
        XCTAssertEqual(home.store.newRecordCount, 1)
        let gone = await home.settles { !home.logIsOpen }
        XCTAssertTrue(gone)
        XCTAssertEqual(home.store.newRecordCount, 1)
    }

    /// A call's banner is over Malinois, and its emblem covers the list: whoever touches the emblem has not seen what came. Back in front, a touch reads it. Red: the
    /// touch of the emblem did.
    func testATouchOfTheEmblemReadsNothing() async throws {
        let home = try home(minute: 60)
        defer { home.close() }
        try await home.open(.log)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        home.store.add(Self.trip())
        home.touch()
        XCTAssertEqual(home.store.newRecordCount, 1, "the emblem was over it")
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        home.touch()
        XCTAssertEqual(home.store.newRecordCount, 0, "a control: in front again")
    }

    /// Malinois leaves the screen with a clip of the log in full screen: at the return Home is there, and no clip over it. Red: Home did not hear that it left.
    func testWhatCoversTheLogGoesAsMalinoisLeavesTheScreen() async throws {
        let home = try home(minute: 60)
        defer { home.close() }
        try await home.open(.log)
        let over = UIViewController()
        over.modalPresentationStyle = .fullScreen
        home.screen.host.present(over, animated: false)
        let up = await home.settles { over.viewIfLoaded?.window != nil }
        XCTAssertTrue(up, "a control: it covers the log")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let gone = await home.settles { home.screen.host.presentedViewController == nil && !home.logIsOpen && home.homeIsThere }
        XCTAssertTrue(gone, "still there")
    }

    // MARK: - What waits for somebody

    /// The log closed by itself: Apple's rating request does not come up on an iPhone that nobody holds. It waits for a touch and Home's next chance. Red: nothing
    /// closes, so it never waits.
    func testTheRatingRequestWaitsForSomebody() async throws {
        let home = try home()
        defer { home.close() }
        try await home.open(.log)
        home.engine.ratingRequestPending = true
        let gone = await home.settles { !home.logIsOpen }
        XCTAssertTrue(gone)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(home.engine.ratingRequestPending, "nobody is there")
        home.touch()
        try await home.open(.log)
        try await home.press(HomeView.eventLogBack)
        let asked = await home.settles { !home.engine.ratingRequestPending }
        XCTAssertTrue(asked, "asked at the owner's own Back")
    }

    // MARK: - Guards

    // MARK: - The first arming screen

    /// The screen with Start countdown, left alone: back to Home after five minutes, disarmed and with no entry, as by its Cancel, and the iPhone may sleep. Nobody is
    /// there, so no log that a tapped alert asked for comes up. A finger begins the five minutes anew (1.18's full review, ruling 7). Red: it stayed, and kept the
    /// iPhone awake without end.
    func testTheFirstArmingScreenGoesBackToHomeWithoutATouch() async throws {
        let (engine, screen) = try firstArmingScreen(minutes: 1.2)
        defer { screen.close() }
        let begun = ContinuousClock.now
        RemotePushCoordinator.shared.onOpenEventLog?()
        XCTAssertTrue(engine.eventLogOpenRequested, "a control: a tapped alert's log waits")
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(500))
            finger(on: screen)
        }
        XCTAssertEqual(engine.state, .guidedAccessCheck, "touched all the while")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "a control: it keeps the iPhone awake")
        let gone = await settles { engine.state == .disarmed }
        XCTAssertTrue(gone, "still there")
        XCTAssertGreaterThan(begun.duration(to: .now), .seconds(3), "it went too early")
        XCTAssertEqual(engine.eventStore.events.compactMap(\.stateChange), [], "no entry")
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "the iPhone may sleep")
        XCTAssertFalse(engine.eventLogOpenRequested, "nobody is there")
    }

    /// "Arm anyway" was asked and nobody answers: the question goes with the screen. Red: both stayed.
    func testTheFirstArmingScreensQuestionGoesWithIt() async throws {
        let (engine, screen) = try firstArmingScreen(minutes: 1.5)
        defer { screen.close() }
        engine.eventStore.switchesForTesting.logSaveFails = true   // a reason: without one it would go by itself
        engine.eventStore.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        engine.startCountdownTapped()
        let asked = await settles { screen.host.presentedViewController != nil }
        XCTAssertTrue(asked, "a control: the question is up")
        let gone = await settles { engine.state == .disarmed && screen.host.presentedViewController == nil }
        XCTAssertTrue(gone, "still up: \(engine.state), \(String(describing: screen.host.presentedViewController))")
    }

    /// The five minutes run while the screen itself is in front: not under "Before you arm", which has its own minute, and not while Malinois isn't in front, as in
    /// iOS's Settings. Back from either, they begin anew. Red for the end alone.
    func testTheFirstArmingScreensWaitStandsStillUnderWhatCoversIt() async throws {
        let (engine, screen) = try firstArmingScreen(minutes: 0.8)
        defer { screen.close() }
        engine.startCountdownTapped()
        XCTAssertNotNil(engine.firstArmBriefing, "a control: Before you arm")
        try await Task.sleep(for: .milliseconds(1_400))
        XCTAssertNotNil(engine.firstArmBriefing, "it stays for its own minute")
        engine.firstArmBriefing = nil
        try await Task.sleep(for: .milliseconds(300))
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(1_400))
        XCTAssertEqual(engine.state, .guidedAccessCheck, "Malinois isn't in front")
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(engine.state, .guidedAccessCheck, "it begins anew")
        let gone = await settles { engine.state == .disarmed }
        XCTAssertTrue(gone, "and ends")
    }

    /// "Before you arm" went by itself, with nobody there, and nothing else changed: the five minutes begin anew and end. Red under a breakage alone: they had run
    /// out under it, so the screen stayed for good. The test above leaves the app right after, which begins them anew too.
    func testTheFirstArmingScreensWaitBeginsAnewAfterBeforeYouArm() async throws {
        let (engine, screen) = try firstArmingScreen(minutes: 0.8)
        defer { screen.close() }
        engine.startCountdownTapped()
        XCTAssertNotNil(engine.firstArmBriefing, "a control: Before you arm")
        try await Task.sleep(for: .milliseconds(1_400))
        XCTAssertEqual(engine.state, .guidedAccessCheck, "a control: under it nothing ends")
        engine.firstArmBriefing = nil
        let gone = await settles { engine.state == .disarmed }
        XCTAssertTrue(gone, "it ends")
    }

    /// A minute in the app, five on the first arming screen, and the listener takes no touch from what lies under it, nor waits for another gesture.
    func testTheMinuteAndTheListener() {
        XCTAssertEqual(EngineTiming.production.openScreenTimeout, 60)
        XCTAssertEqual(EngineTiming.production.firstArmingScreenTimeout, 300)
        let listener = EveryTouchRecognizer(ScreenRest()), other = UITapGestureRecognizer()
        XCTAssertFalse(listener.cancelsTouchesInView || listener.delaysTouchesBegan || listener.delaysTouchesEnded)
        XCTAssertFalse(listener.canPrevent(other) || listener.canBePrevented(by: other))
    }

    // MARK: - Helpers

    private final class Shows: ObservableObject { @Published var it = true; var gone = 0 }

    private struct OneOrNone<Content: View>: View {
        @ObservedObject var shows: Shows
        @ViewBuilder let content: Content
        var body: some View { if shows.it { content } else { Text("the list") } }
    }

    private static func trip() -> Event {
        let at = Date()
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    /// Whether `screen`, alone with a minute of 0.6 s, stays while what `begin` starts is under way, and closes a whole minute after its `end`.
    private func holds(_ what: String, _ screen: Screen, begin: () -> (@MainActor () -> Void)?, underWay: () -> Bool, end: () -> Void) async throws {
        var closed: ContinuousClock.Instant?
        let offered = await settles { begin() != nil }
        XCTAssertTrue(offered, "\(what): a control, its button: \(screen.recorder.actions.keys.sorted())")
        screen.rest.begin(limit: 0.6) { closed = .now }
        begin()?()
        let runs = await settles { screen.rest.somebodyIsThere(); return underWay() }
        XCTAssertTrue(runs, "\(what): a control, it is under way")
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertNil(closed, "\(what): it closed meanwhile")
        let ended = ContinuousClock.now
        end()
        let gone = await settles { closed != nil }
        XCTAssertTrue(gone, "\(what): and never closes after it")
        XCTAssertGreaterThan(ended.duration(to: closed ?? ended), .seconds(0.55), "\(what): a whole minute after it")
    }

    /// Presses `label`, whose sheet waits until `goOn`: `screen`, alone with a minute of 0.6 s, stays all the while, and still as the sheet comes.
    private func staysUntilTheSheet(_ screen: Screen, press label: String, goOn: () -> Void) async throws {
        let offered = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(offered, "a control, its button: \(screen.recorder.actions.keys.sorted())")
        var closed = false
        screen.rest.begin(limit: 0.6) { closed = true }
        screen.recorder.actions[label]?()
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertNil(screen.host.presentedViewController, "a control: the sheet waits")
        XCTAssertFalse(closed, "it closed under a Share that was on its way")
        goOn()
        let came = await settles { screen.host.presentedViewController != nil }
        XCTAssertTrue(came, "a control: the sheet comes")
        XCTAssertFalse(closed, "and it closed as the sheet came")
    }

    /// Something that goes on until the test ends it.
    @MainActor
    private final class Turn {
        private var waiting: CheckedContinuation<Void, Never>?
        var isHeld: Bool { waiting != nil }
        func wait() async { await withCheckedContinuation { waiting = $0 } }
        func end() { waiting?.resume(); waiting = nil }
    }

    /// `view` as one of Home's screens, alone.
    private func alone(_ view: some View, _ engine: MonitoringEngine) throws -> Screen {
        let rest = ScreenRest()
        return try Screen(NavigationStack { view }
            .environmentObject(engine).environmentObject(engine.settings).environmentObject(engine.cloud).environmentObject(engine.eventStore)
            .environmentObject(CameraController()).environment(\.scenePhase, .active).environment(\.screenRest, rest), rest)
    }

    /// The owner tapped ARM: the first arming screen, in a window that stays up, with "Before you arm" due at Start countdown.
    private func firstArmingScreen(minutes: TimeInterval) throws -> (engine: MonitoringEngine, screen: Screen) {
        let key = "com.malinois.onboarding.acknowledgedDisarmBriefing", before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(false, forKey: key)
        addTeardownBlock { UserDefaults.standard.set(before, forKey: key) }
        let engine = engine(fiveMinutes: minutes)
        engine.beginArming()
        XCTAssertEqual(engine.state, .guidedAccessCheck, "a control: the first screen")
        return (engine, try alone(ArmingView(), engine))
    }

    private func finger(on screen: Screen) {
        let listener = screen.window.gestureRecognizers?.lazy.compactMap { $0 as? EveryTouchRecognizer }.first
        listener?.touchesBegan([], with: UIEvent())
        listener?.touchesEnded([], with: UIEvent())
    }

    private func engine(minute: TimeInterval = 60, fiveMinutes: TimeInterval = 300) -> MonitoringEngine {
        var timing = EngineCharacterizationTests.fastTiming
        timing.openScreenTimeout = minute
        timing.firstArmingScreenTimeout = fiveMinutes
        let settings = AppSettings(alarm: true), store = EventStore()
        settings.requireGuidedAccess = false
        store.completeRestore()
        return TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(), camera: FakeCamera(), timing: timing))
    }

    private func settles(within seconds: Double = 5, _ condition: () -> Bool) async -> Bool { await Screen.settles(within: seconds, condition) }

    /// Home over a test's own services, its log holding `events`, all read.
    private func home(_ events: [Event] = [], minute: TimeInterval = Item290OpenScreensTests.minute) throws -> Home {
        let engine = engine(minute: minute), store = engine.eventStore
        events.forEach { store.add($0) }
        store.markAllSeen()
        let view = HomeView()
            .environmentObject(engine).environmentObject(engine.settings).environmentObject(engine.cloud).environmentObject(store)
            .environmentObject(CameraController())
            .environment(\.scenePhase, .active)
        return Home(engine: engine, store: store, settings: engine.settings, screen: try Screen(view))
    }

    /// A screen in a window that stays up until `close()`, with what it reports.
    @MainActor
    private final class Screen {
        let recorder = OnScreenRecorder()
        let host: UIViewController
        let window: UIWindow
        /// The minute of a screen that is laid out alone. Home has its own.
        let rest: ScreenRest

        init(_ view: some View, _ rest: ScreenRest = ScreenRest()) throws {
            self.rest = rest
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host has no window scene")
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
            let hosting = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
            hosting.safeAreaRegions = []
            host = hosting
            window.rootViewController = host
            window.isHidden = false
        }

        func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        /// The player of the clip on the screen.
        var player: AVPlayer? {
            func find(_ controller: UIViewController) -> AVPlayer? {
                (controller as? AVPlayerViewController)?.player ?? controller.children.lazy.compactMap(find).first
            }
            return find(host)
        }

        /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
        static func settles(within seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
            let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
            return condition()
        }
    }

    @MainActor
    private struct Home {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let screen: Screen

        var logIsOpen: Bool { screen.recorder.actions[HomeView.eventLogBack] != nil }
        var eventIsOpen: Bool { screen.recorder.actions["Share evidence"] != nil }
        var isOpen: Bool { logIsOpen || screen.host.presentedViewController != nil }
        var homeIsThere: Bool { screen.recorder.actions[HomeView.eventLogAction] != nil }

        func close() { screen.close() }

        func settles(_ condition: () -> Bool) async -> Bool { await Screen.settles(within: 6, condition) }

        /// Whoever presses with a finger touches the iPhone too.
        func press(_ label: String, byAFinger: Bool = true) async throws {
            let offered = await settles { screen.recorder.actions[label] != nil }
            XCTAssertTrue(offered, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
            if byAFinger { finger() }
            screen.recorder.actions[label]?()
        }

        /// Opens `gate`'s screen from Home by the pad's right answer, and touches it once it is there, or with `touched` false doesn't. Says when it did, which is no
        /// later than the minute began.
        @discardableResult
        func open(_ gate: HomeView.Gate, touched: Bool = true) async throws -> ContinuousClock.Instant {
            try await press(gate == .log ? HomeView.eventLogAction : gate == .settings ? HomeView.settingsAction : HomeView.testSensorsAction)
            try await Task.sleep(for: .milliseconds(700))   // the pad is up for good
            try await press(HomeView.answerAction(gate))
            let open = await settles {
                screen.recorder.actions[HomeView.answerAction(gate)] == nil && (gate == .log ? logIsOpen : screen.host.presentedViewController != nil)
            }
            XCTAssertTrue(open, "\(gate) opened: \(screen.recorder.shown)")
            let now = ContinuousClock.now
            if touched { finger() }
            return now
        }

        /// The first event's own screen, opened by its row in the list.
        func openTheFirstEvent() async throws {
            func lists(_ view: UIView) -> [UICollectionView] { (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists) }
            let ready = await settles { lists(screen.window).contains { $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) > 1 } }
            XCTAssertTrue(ready, "a control: the log's list")
            let list = try XCTUnwrap(lists(screen.window).first { $0.numberOfItems(inSection: 0) > 1 })
            let row = IndexPath(item: list.numberOfItems(inSection: 0) - 1, section: 0)
            finger()
            list.delegate?.collectionView?(list, didSelectItemAt: row)
            let open = await settles { finger(); return eventIsOpen }   // the minute does not end while a loaded Mac draws
            XCTAssertTrue(open, "a control: the event's screen")
            let gone = await settles { finger(); return list.window == nil }
            XCTAssertTrue(gone, "a control: the list has gone from the screen")
            try await Task.sleep(for: .milliseconds(100))   // and SwiftUI has said so
        }

        /// A finger down and up, as iOS tells the listener on the window.
        func touch() {
            XCTAssertNotNil(listener, "a listener on the window")
            finger()
        }

        private var listener: EveryTouchRecognizer? { screen.window.gestureRecognizers?.lazy.compactMap { $0 as? EveryTouchRecognizer }.first }

        private func finger() {
            listener?.touchesBegan([], with: UIEvent())
            listener?.touchesEnded([], with: UIEvent())
        }

        func type(_ pin: String) async throws {
            for digit in pin.map(String.init) { try await press("PIN key " + digit) }
            if screen.recorder.actions["PIN key ✓"] != nil { try await press("PIN key ✓") }
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}
