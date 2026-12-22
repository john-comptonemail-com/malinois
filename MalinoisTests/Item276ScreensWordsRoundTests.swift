//
//  Item276ScreensWordsRoundTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 5, task 2's round, after gpt6.3-astra's end look at 1b9f7b6 (NOT READY TO MERGE; the owner,
//  2026-12-16: "yes to the round", and for its words "yes, words approved, as you recommend"). f5w2 to f5w5: the siren's
//  log entry and Home's notice decided per alert, at every end of an alert, from whether the siren was asked for, ever
//  played and failed to start, and whether the cause is known. f5w1: "Checking iCloud…" while an earlier ARM tap's save
//  is still out. f5w6: Home's line names the record only while the Event Log has it. f5w10 to f5w12: the device probe's
//  decisions, checked on the simulator. f5w13 to f5w18: the tests the end look asked for. Written before the change, red
//  at that commit against compile-only stubs; the tests named as guards pass on both sides and fail under the mutation
//  the look named. f5w8, added after the round (the owner, 2026-12-16: "yes to f5w8"): the line's saved key read only as
//  a stored true or false, red first on its own.
//
//  The last round, after gpt6.3-astra's follow-up look at f8e7bcb (NOT READY TO MERGE; the owner, 2026-12-16: "a", a
//  last round, then the merge without another look): f5v1, each owner's ARM tap counted from its account lookup's start;
//  f5v3, Home's siren notice follows the last alert, gone when its siren sounded; f5v4, the notice's second sentence
//  only when that alert's capture ran normally, so with the camera off (most tests here) the first sentence alone; and
//  astra's four sequences, f5v12 to f5v15, guards against the mutations the look named.
//

import CloudKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item276ScreensWordsRoundTests: XCTestCase {

    private static let entryWithCause = "The siren couldn't sound during an alert: a call or another app was using the audio"
    private static let entryNoCause = "The siren couldn't sound during an alert"
    private static let noticeWithCause = "The siren couldn't sound during the last alert - the audio output was held (a call "
        + "or another app). The alert and evidence capture ran normally."
    private static let noticeNoCause = "The siren couldn't sound during the last alert. The alert and evidence capture ran "
        + "normally."
    /// The two notices' first sentences alone: an alert whose capture did not run normally, or made none (f5v4).
    private static let noticeWithCauseAlone = "The siren couldn't sound during the last alert - the audio output was held "
        + "(a call or another app)."
    private static let noticeNoCauseAlone = "The siren couldn't sound during the last alert."
    private static let captureFailed = "A camera capture failed - an event may be missing its photo or clip."
    private static let interrupted = "An armed session was interrupted: Malinois stopped or the iPhone restarted while "
        + "armed. The Event Log has the record."
    private static let interruptedShort = "An armed session was interrupted: Malinois stopped or the iPhone restarted while "
        + "armed."
    private static let checking = "Checking iCloud…"
    private static let lowBattery = "The battery is at 20% or less and not charging. Plug in this iPhone, or it may shut "
        + "down while armed."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276WordsRound")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - f5w2 to f5w5 and f5w13: the siren's outcome, decided per alert, through real sequences

    /// A phone in Siren mode with no ramp, Touch and Motion only (no camera or microphone to release), its alert lasting
    /// `alert` seconds unless tripped again.
    private func sirenPhone(alert: TimeInterval, _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = alert
        return Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.enabledSensors = [.touch, .motion]
            configure($0)
        }
    }

    /// The siren's entries in the log, newest first.
    private func sirenEntries(_ phone: Item265ArmingPhone) -> [Event] {
        phone.store.events.filter { [Event.sirenNotSoundedKind, Event.sirenNotSoundedNoCauseKind].contains($0.stateChange) }
    }

    private func kinds(_ phone: Item265ArmingPhone) -> [String] { phone.store.events.compactMap(\.stateChange) }

    /// Trips Motion, and waits for the alert and for the siren to be asked to sound.
    private func alert(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.alertActive }, timeout: 3), "the alert starts",
                      file: file, line: line)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.soundRequestsForTesting >= 1 }, timeout: 3),
                      "the siren is asked to sound", file: file, line: line)
    }

    private func wait(_ seconds: TimeInterval) { Item265ArmingRig.pump(until: { false }, timeout: seconds) }

    /// An alert whose every start iOS refuses because something else has the audio (its insufficient-priority answer),
    /// ended by its own time: one entry, naming the cause in the approved words, and Home's notice of 1.15, its first
    /// sentence alone, as the camera is off and the alert made no capture (f5v4). Red: no entry, the alert ending before
    /// a run of six refused starts (f5w3).
    func testAnAlertWhoseStartsAreRefusedForTheAudioLeavesOneEntryWithItsCause() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000   // every start refused: the audio is taken
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends on its own")
        let found = sirenEntries(phone)
        XCTAssertEqual(found.map(\.stateChange), [Event.sirenNotSoundedKind], "\(kinds(phone))")
        XCTAssertEqual(found.first?.sensorSummary, Self.entryWithCause)
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCauseAlone)
        phone.engine.disarm()
        XCTAssertEqual(sirenEntries(phone).count, 1, "the disarm adds none: \(kinds(phone))")
    }

    /// An alert whose player refuses every start, the audio session granted: one entry that names no cause, and Home's
    /// notice without one, in the approved words, its first sentence alone with the camera off (f5w5, f5v4). Red: no
    /// entry.
    func testAnAlertWhosePlayerRefusesToStartLeavesTheEntryWithoutACause() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.playFailuresForTesting = 1_000   // the player answers false to every start
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends on its own")
        let found = sirenEntries(phone)
        XCTAssertEqual(found.map(\.stateChange), [Event.sirenNotSoundedNoCauseKind], "\(kinds(phone))")
        XCTAssertEqual(found.first?.sensorSummary, Self.entryNoCause)
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeNoCauseAlone)
        phone.engine.disarm()
    }

    /// Different causes in one alert (the audio taken once, then the player refusing): the entry names no cause (f5w5).
    /// Red: no entry.
    func testDifferentCausesInOneAlertLeaveTheEntryWithoutACause() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1   // the first start: the audio taken
        phone.engine.siren.playFailuresForTesting = 1_000     // every later one: the player refuses
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends on its own")
        XCTAssertEqual(sirenEntries(phone).map(\.stateChange), [Event.sirenNotSoundedNoCauseKind], "\(kinds(phone))")
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeNoCauseAlone)
        phone.engine.disarm()
    }

    /// Different causes in the other order: the player refuses the first start, then iOS refuses the audio for every
    /// later one: the entry names no cause. A guard against astra's mutation (f5v12: the last refusal decides the cause).
    func testDifferentCausesInTheOtherOrderLeaveTheEntryWithoutACause() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.playFailuresForTesting = 1   // the first start: the player refuses
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.playFailuresForTesting == 0 }, timeout: 3),
                      "the first start refused by the player")
        phone.engine.siren.activationFailuresForTesting = 1_000   // every later one, 0.4 s on: the audio taken
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends on its own")
        XCTAssertEqual(sirenEntries(phone).map(\.stateChange), [Event.sirenNotSoundedNoCauseKind], "\(kinds(phone))")
        phone.engine.disarm()
    }

    /// A disarm after two refused starts, well before six: one entry, in the armed session, written before "disarmed"
    /// (f5w3). Red: no entry.
    func testADisarmAfterTwoRefusedStartsLeavesOneEntryBeforeDisarmed() throws {
        let phone = sirenPhone(alert: 30)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        alert(phone)
        wait(0.5)   // a second start, 0.4 s after the first
        phone.engine.disarm()
        let found = sirenEntries(phone)
        XCTAssertEqual(found.map(\.stateChange), [Event.sirenNotSoundedKind], "\(kinds(phone))")
        let disarmed = try XCTUnwrap(phone.store.events.first { $0.stateChange == "disarmed" })
        XCTAssertEqual(found.first?.armedSession, disarmed.armedSession, "in the armed session")
        let order = kinds(phone)   // newest first
        let entry = try XCTUnwrap(order.firstIndex(of: Event.sirenNotSoundedKind))
        XCTAssertGreaterThan(entry, try XCTUnwrap(order.firstIndex(of: "disarmed")), "before \"disarmed\": \(order)")
    }

    /// An alert that trips go on extending, every start refused, each extension beginning a new run of tries: one entry
    /// when it ends (f5w3). Red: no entry, no run reaching six.
    func testAnAlertExtendedByTripsWhoseStartsAreRefusedLeavesOneEntry() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        alert(phone)
        for _ in 0..<4 {
            wait(0.5)
            phone.engine.handleTrip(.motion)   // the alert extended, the siren asked again
        }
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends")
        XCTAssertGreaterThanOrEqual(phone.engine.siren.soundRequestsForTesting, 3, "asked again as the alert was extended")
        XCTAssertEqual(sirenEntries(phone).count, 1, "\(kinds(phone))")
        phone.engine.disarm()
    }

    /// A siren that played, then failed every restart after an interruption, a whole run of six: it did sound in this
    /// alert, so no entry and no notice (f5w4). Red: an entry, from the restart's run alone.
    func testASirenThatPlayedAndThenFailedToRestartLeavesNoEntry() {
        let phone = sirenPhone(alert: 30)
        Item265ArmingRig.arm(phone)
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "it plays")
        phone.engine.siren.activationFailuresForTesting = 1_000   // from here every start is refused
        phone.engine.siren.silenceForTesting()                   // an interruption stops the player
        phone.engine.siren.ensureSounding()                      // as the re-check or the interruption's end asks again
        wait(2.8)                                                // a whole run of six refused restarts
        phone.engine.disarm()
        XCTAssertEqual(sirenEntries(phone).count, 0, "\(kinds(phone))")
        XCTAssertNil(phone.engine.sirenNotice)
    }

    /// The control: an alert whose siren plays leaves no entry. A guard.
    func testAnAlertWhoseSirenPlayedLeavesNoEntry() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends on its own")
        phone.engine.disarm()
        XCTAssertEqual(sirenEntries(phone).count, 0, "\(kinds(phone))")
        XCTAssertNil(phone.engine.sirenNotice)
    }

    /// Two starts refused, the third plays, then a disarm: it sounded in this alert, so no entry in the log and no notice
    /// on Home. A guard against astra's mutation (f5v13: playback credited only on the first try).
    func testARetryThatPlaysAfterTwoRefusedStartsLeavesNoEntryAndNoNotice() {
        let phone = sirenPhone(alert: 30)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 2   // two starts refused, the third plays
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "the third start plays")
        phone.engine.disarm()
        XCTAssertEqual(sirenEntries(phone).count, 0, "\(kinds(phone))")
        XCTAssertNil(phone.engine.sirenNotice)
    }

    /// An alert whose every start is refused, ended by its own time, then a later alert in the same armed session whose
    /// siren plays, ended by its own time, then a disarm: Home's notice follows the last alert, so it goes when that alert
    /// has sounded, and the disarm after it changes nothing; the first alert's entry stays in the log (f5v3). Red: the
    /// first alert's notice stays, saying the last alert was silent.
    func testAnAlertThatSoundsAfterASilentOneTakesHomesNoticeAway() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the first alert ends")
        XCTAssertNotNil(phone.engine.sirenNotice, "the silent alert's notice")
        phone.engine.siren.activationFailuresForTesting = 0
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "the later alert plays")
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the later alert ends")
        XCTAssertNil(phone.engine.sirenNotice, "the last alert sounded")
        phone.engine.disarm()
        XCTAssertNil(phone.engine.sirenNotice, "the disarm after it changes nothing")
        XCTAssertEqual(sirenEntries(phone).count, 1, "the first alert's entry stays: \(kinds(phone))")
    }

    /// A silent alert that has ended, then a disarm with no alert under way: the notice stays, the last alert's result
    /// (f5v3). A guard: right at the red commit too.
    func testADisarmAfterASilentAlertHasEndedLeavesItsNotice() {
        let phone = sirenPhone(alert: 1)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.playFailuresForTesting = 1_000
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "the alert ends")
        let notice = phone.engine.sirenNotice
        XCTAssertNotNil(notice, "the silent alert's notice")
        phone.engine.disarm()
        XCTAssertEqual(phone.engine.sirenNotice, notice, "the disarm leaves the last alert's result")
    }

    /// A signal loss's alert whose every start is refused, ended by the network's return: its entry at that end; a later
    /// alert that plays, then a disarm, add no entry (f5w2). Home's notice follows the last alert: the first's, its first
    /// sentence alone with the camera off, then gone, as the later alert sounded (f5v3, astra's sequence). Red: no entry
    /// at all; at the last round's red commit, the first alert's notice still there after the later alert sounded.
    func testTheNetworksReturnEndsTheAlertWithItsEntryAndALaterAlertChangesNothing() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.2
        timing.alertDuration = 30
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.jammingResponse = true
            $0.enabledSensors = [.touch, .motion]
        }
        phone.engine.simulateConnectivityForTesting(online: true)   // a path at the arm: the canary's baseline
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        phone.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.escalation == .blackout }, timeout: 3),
                      "the signal loss's alert")
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.soundRequestsForTesting >= 1 }, timeout: 3),
                      "the siren is asked to sound")
        wait(0.5)
        phone.engine.simulateConnectivityForTesting(online: true)   // the network returns: the alert ends
        XCTAssertFalse(phone.engine.alertActive, "ended by the network's return")
        let first = sirenEntries(phone)
        XCTAssertEqual(first.map(\.stateChange), [Event.sirenNotSoundedKind], "\(kinds(phone))")
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCauseAlone, "the signal loss's alert: no capture of its own")
        phone.engine.siren.activationFailuresForTesting = 0
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "the later alert plays")
        phone.engine.disarm()
        XCTAssertEqual(sirenEntries(phone).map(\.id), first.map(\.id), "the first alert's entry alone: \(kinds(phone))")
        XCTAssertNil(phone.engine.sirenNotice, "the last alert sounded (f5v3)")
    }

    /// The microphone's release came late, so Malinois's own camera may have had the audio: refused starts leave the
    /// entry without a cause, whatever iOS answered (f5w5). Red: no entry, or one naming a call or another app.
    func testRefusedStartsAfterALateMicrophoneReleaseLeaveTheEntryWithoutACause() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sirenMicReleaseWait = 0.2
        timing.alertDuration = 2
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.captureMode = .clip3
            $0.cameraPosition = .front
            $0.enabledSensors = [.touch, .motion, .camera]
        }
        phone.camera.holdMicDrop = true   // the camera's queue does not answer: the release comes late
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000   // iOS's insufficient-priority answer each time
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends on its own")
        XCTAssertEqual(sirenEntries(phone).map(\.stateChange), [Event.sirenNotSoundedNoCauseKind], "\(kinds(phone))")
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeNoCause)
        phone.camera.releaseMicDrop()
        phone.engine.disarm()
    }

    /// A phone in Siren mode with the camera on, a photo of the front camera for each trip, the photo failing when
    /// `photoFails` is set, its alert lasting a second unless tripped again.
    private func capturingSirenPhone(photoFails: Bool) -> Item265ArmingPhone {
        let phone = sirenPhone(alert: 1) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
        }
        if photoFails { phone.camera.stillError = CameraController.CameraError.captureFailed }
        return phone
    }

    /// The trip's photo fails and every start of the siren is refused for the audio: the camera's warning, and Home's
    /// notice without its second sentence, which says the capture ran normally (f5v4). Red: the whole notice beside the
    /// camera's warning.
    func testAFailedCaptureLeavesTheNoticeWithItsCauseWithoutItsSecondSentence() {
        let phone = capturingSirenPhone(photoFails: true)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends on its own")
        XCTAssertEqual(phone.engine.cameraNotice, Self.captureFailed)
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCauseAlone)
        phone.engine.disarm()
    }

    /// The same with the player refusing every start: the notice without a cause, its first sentence alone (f5v4). Red:
    /// the whole notice.
    func testAFailedCaptureLeavesTheNoticeWithoutACauseWithoutItsSecondSentence() {
        let phone = capturingSirenPhone(photoFails: true)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.playFailuresForTesting = 1_000
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends on its own")
        XCTAssertEqual(phone.engine.cameraNotice, Self.captureFailed)
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeNoCauseAlone)
        phone.engine.disarm()
    }

    /// The control: the trip's photo saved, every start refused for the audio: the whole notice of 1.15, its capture
    /// having run normally (f5v4). A guard: right at the red commit too.
    func testASavedCaptureLeavesTheWholeNotice() throws {
        let phone = capturingSirenPhone(photoFails: false)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        alert(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends on its own")
        let trip = try XCTUnwrap(phone.store.events.first { $0.triggeredSensors.contains(.motion) }, "the trip's record")
        XCTAssertNotNil(trip.mediaFilename, "its photo saved")
        XCTAssertNil(trip.captureFailure)
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCause)
        phone.engine.disarm()
    }

    /// A trip while the owner may be typing on the disarm pad: its warning put off, its photo saved; the pad closed without
    /// a correct PIN shows the warning, whose siren never sounds: the whole notice, as that warning's capture ran normally
    /// (f5v4). A guard against leaving the put-off warning's capture out of its alert.
    func testAPutOffWarningsSavedCaptureLeavesTheWholeNotice() {
        let phone = capturingSirenPhone(photoFails: false)
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)   // a trip while the owner may be typing: its warning is put off
        XCTAssertTrue(Item265ArmingRig.pump(until: {
            phone.engine.state == .armed && phone.store.events.contains { $0.triggeredSensors.contains(.motion)
                && $0.mediaFilename != nil }
        }, timeout: 3), "the trip's response ends, its photo saved")
        XCTAssertFalse(phone.engine.alertActive, "its warning put off while the pad is up")
        phone.engine.endDisarmEntry()   // closed without a correct PIN: the warning shows
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.alertActive }, timeout: 3), "the put-off warning")
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "it ends on its own")
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCause)
        phone.engine.disarm()
    }

    /// A signal loss's alert with the camera on: its frame saved, every start refused for the audio, ended by the
    /// network's return: the whole notice, as the alert's capture, its frame, ran normally (f5v4). A guard against
    /// leaving the frame out of its alert.
    func testASignalLossesSavedFrameLeavesTheWholeNotice() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.2
        timing.alertDuration = 30
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.jammingResponse = true
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
        }
        phone.engine.simulateConnectivityForTesting(online: true)   // a path at the arm: the canary's baseline
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 1_000
        phone.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.escalation == .blackout }, timeout: 3),
                      "the signal loss's alert")
        XCTAssertTrue(Item265ArmingRig.pump(until: {
            phone.store.events.contains { $0.triggeredSensors.isEmpty && $0.mediaFilename != nil }
        }, timeout: 3), "its frame saved")
        wait(0.5)
        phone.engine.simulateConnectivityForTesting(online: true)   // the network returns: the alert ends
        XCTAssertFalse(phone.engine.alertActive, "ended by the network's return")
        XCTAssertEqual(phone.engine.sirenNotice, Self.noticeWithCause)
        phone.engine.disarm()
    }

    /// The siren's outcome is taken once, and a stop forgets one not taken. Red: nothing to take.
    func testTheSirensOutcomeIsTakenOnceAndAStopForgetsIt() {
        let siren = SirenPlayer()
        siren.playFailuresForTesting = 1_000
        siren.start()
        wait(0.5)
        XCTAssertEqual(siren.takeAlertOutcome(), .didNotSound(causeKnown: false), "asked, never played, refused")
        XCTAssertEqual(siren.takeAlertOutcome(), .nothing, "taken once")
        siren.stop()
        siren.start()
        wait(0.5)
        siren.stop()
        XCTAssertEqual(siren.takeAlertOutcome(), .nothing, "a stop forgets it")
    }

    /// The entry without a cause: its words, every word on its row, read by another device from iCloud, and no alert to
    /// the other devices. Red: no sentence for the kind, and another device drops it.
    func testTheEntryWithoutACauseInItsWordsOnItsRowAndOnAnotherDevice() throws {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        let entry = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: Event.sirenNotSoundedNoCauseKind)
        XCTAssertEqual(entry.sensorSummary, Self.entryNoCause)
        XCTAssertNil(EventRow.summaryLineLimit(for: entry), "every word on its row")
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: Event.sirenNotSoundedNoCauseKind), "no alert")
        let record = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2, recordID: CKRecord.ID(recordName: "state-y"))
        record["eventID"] = UUID().uuidString as CKRecordValue
        record["kind"] = Event.sirenNotSoundedNoCauseKind as CKRecordValue
        record["startDate"] = at as CKRecordValue
        record["deviceName"] = "iPhone Air" as CKRecordValue
        let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: record), "another device drops the kind")
        XCTAssertEqual(copy.stateChange, Event.sirenNotSoundedNoCauseKind)
        XCTAssertEqual(copy.sensorSummary, Self.entryNoCause)
    }

    // MARK: - f5w1, f5w16, f5w17: "Checking iCloud…" while an ARM tap's checks are out

    /// A verified Pro phone with nothing else to warn about.
    private func quietPhone() async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        phone.engine.outputVolumeForTesting = { 1.0 }
        phone.engine.devicePasscodeMissingForTesting = false
        phone.engine.settingsWereResetForTesting = false
        phone.engine.batteryForTesting = { (1.0, .unplugged) }
        return phone
    }

    private func arming(_ phone: Item265Phone) -> some View {
        ArmingView()
            .environmentObject(phone.engine)
            .environmentObject(phone.entitlements)
            .environmentObject(phone.settings)
    }

    private func settle(_ seconds: Double = 0.5) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// A first arm cancelled on its first screen while its save is out, then a second arm whose checks answer: the second
    /// arm's list says "Checking iCloud…", not "Nothing to fix.", until the first save answers; a full iCloud from that
    /// answer shows at once, as a refusal always has (f5w1). Red: "Nothing to fix.", then the full iCloud's line.
    func testAnEarlierArmsSaveStillOutLeavesTheNextArmChecking() async throws {
        let phone = try await quietPhone()
        let first = Item265Gate()
        phone.checks.saveGate = first
        let screen = try layOut(arming(phone))
        defer { screen.close(); first.open() }
        phone.engine.beginArming()
        let out = await Item265Rig.waitUntil(timeout: 3) { first.waiting }
        XCTAssertTrue(out, "the first arm's save is out")
        phone.engine.cancelArming()   // on its first screen
        phone.checks.saveGate = nil   // the second arm's save answers at once, and lands
        phone.engine.beginArming()
        let second = await Item265Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 2 }
        XCTAssertTrue(second, "the second arm's save is made")
        await settle()
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        phone.checks.answer = CKError(.quotaExceeded)   // the first save's answer: a full iCloud
        first.open()
        let full = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.iCloudFullLine) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(full, "the refusal at once: \(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The other order: the first save lands while the second arm's is out: "Checking iCloud…" until the second answers,
    /// then "Nothing to fix." (f5w1). A guard: right at the red commit too.
    func testAFirstSaveThatLandsLeavesTheNextArmCheckingUntilItsOwnAnswers() async throws {
        let phone = try await quietPhone()
        let first = Item265Gate(), second = Item265Gate()
        phone.checks.saveGate = first
        let screen = try layOut(arming(phone))
        defer { screen.close(); first.open(); second.open() }
        phone.engine.beginArming()
        let out = await Item265Rig.waitUntil(timeout: 3) { first.waiting }
        XCTAssertTrue(out, "the first arm's save is out")
        phone.engine.cancelArming()
        phone.checks.saveGate = second
        phone.engine.beginArming()
        let both = await Item265Rig.waitUntil(timeout: 3) { second.waiting }
        XCTAssertTrue(both, "the second arm's save is out")
        first.open()   // lands
        await settle()
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        second.open()
        let answered = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(answered, "\(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The account lookups of `phone`: the first ones wait at `held` until the test opens it, failing then when `fails`,
    /// and every lookup begun after `free` is opened answers at once.
    private func holdTheFirstLookups(_ phone: Item265Phone, at held: Item265Gate, until free: Item265Gate,
                                     fails: Bool = false) {
        phone.cloud.accountIdentityForTesting = {
            if !free.opened {
                await held.wait()
                if fails { throw CKError(.networkFailure) }
            }
            return "account-a"
        }
    }

    /// A first arm cancelled on its first screen while its account lookup is still out, before any save; a second arm
    /// whose checks all answer: "Checking iCloud…", not "Nothing to fix.", while the first lookup is out; that lookup then
    /// answers, the first tap's save is made and refused for a full iCloud, which shows at once (f5v1). Red: "Nothing to
    /// fix.", then "Checking iCloud…" again, then the full iCloud's line.
    func testAnEarlierTapCancelledWhileItsLookupIsOutLeavesTheNextArmChecking() async throws {
        let phone = try await quietPhone()
        let lookup = Item265Gate(), free = Item265Gate()
        holdTheFirstLookups(phone, at: lookup, until: free)
        let screen = try layOut(arming(phone))
        defer { screen.close(); free.open(); lookup.open() }
        phone.engine.beginArming()
        let out = await Item265Rig.waitUntil(timeout: 3) { lookup.waiting }
        XCTAssertTrue(out, "the first tap's lookup is out")
        phone.engine.cancelArming()   // on its first screen, before the lookup's answer
        free.open()                   // the second tap's lookup answers at once
        phone.engine.beginArming()
        let second = await Item265Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 1 && phone.checks.deleted.count == 1 }
        XCTAssertTrue(second, "the second tap's save made, landed and its record deleted")
        await settle()
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        phone.checks.answer = CKError(.quotaExceeded)   // the first tap's save, once made: a full iCloud
        lookup.open()
        let full = await Item265Rig.waitUntil(timeout: 3) {
            phone.checks.saved.count == 2 && screen.recorder.shown.contains(ArmCheck.iCloudFullLine)
                && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(full, "the first tap's save made, its refusal at once: \(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The first tap's lookup, still out when its arm was cancelled, fails: that tap can no longer make a save, so the
    /// second arm's list is free of it and says "Nothing to fix." (f5v1). A guard against counting a lookup with no end.
    func testAnEarlierTapWhoseLookupFailsLeavesTheNextArmsListFree() async throws {
        let phone = try await quietPhone()
        let lookup = Item265Gate(), free = Item265Gate()
        holdTheFirstLookups(phone, at: lookup, until: free, fails: true)
        let screen = try layOut(arming(phone))
        defer { screen.close(); free.open(); lookup.open() }
        phone.engine.beginArming()
        let out = await Item265Rig.waitUntil(timeout: 3) { lookup.waiting }
        XCTAssertTrue(out, "the first tap's lookup is out")
        phone.engine.cancelArming()
        free.open()
        phone.engine.beginArming()
        let second = await Item265Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 1 && phone.checks.deleted.count == 1 }
        XCTAssertTrue(second, "the second tap's save made, landed and its record deleted")
        lookup.open()   // the first lookup fails: no save from that tap
        let answered = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(answered, "\(screen.recorder.shown)")
        XCTAssertEqual(phone.checks.saved.count, 1, "no save from the first tap")
        phone.engine.cancelArming()
    }

    /// Three taps: the first two cancelled with their saves out, the third's save landing, then the first's: the second's
    /// save still out, so "Checking iCloud…" stays until it answers. A guard against astra's mutation (f5v14: only the
    /// first save out kept across arms).
    func testTheSecondOfThreeTapsStillOutLeavesTheListCheckingAfterTheFirstAnswers() async throws {
        let phone = try await quietPhone()
        let first = Item265Gate(), second = Item265Gate()
        let screen = try layOut(arming(phone))
        defer { screen.close(); first.open(); second.open() }
        phone.checks.saveGate = first
        phone.engine.beginArming()
        let one = await Item265Rig.waitUntil(timeout: 3) { first.waiting }
        XCTAssertTrue(one, "the first tap's save is out")
        phone.engine.cancelArming()
        phone.checks.saveGate = second
        phone.engine.beginArming()
        let two = await Item265Rig.waitUntil(timeout: 3) { second.waiting }
        XCTAssertTrue(two, "the second tap's save is out")
        phone.engine.cancelArming()
        phone.checks.saveGate = nil   // the third tap's save answers at once, and lands
        phone.engine.beginArming()
        let three = await Item265Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 3 }
        XCTAssertTrue(three, "the third tap's save is made")
        first.open()   // the first tap's save lands
        await settle()
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "the second still out: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        second.open()
        let answered = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(answered, "\(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The alert setup alone still out after the save has landed: "Checking iCloud…" until the setup answers. A guard
    /// against astra's mutation (f5w16: only the save counted).
    func testTheAlertSetupAloneStillOutLeavesTheListChecking() async throws {
        let phone = try await quietPhone()
        let setup = Item265Gate()
        phone.cloud.subscriptionSaveForTesting = { _ in await setup.wait(); return true }   // the setup's saves out
        let screen = try layOut(arming(phone))
        defer { screen.close(); setup.open() }
        phone.engine.beginArming()
        let saved = await Item265Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 1 && setup.waiting }
        XCTAssertTrue(saved, "the save made, the setup out")
        await settle()
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        setup.open()
        let answered = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(answered, "\(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The countdown's own row, read once the first screen's heading has gone and a countdown-only line is in. A guard
    /// against astra's mutation (f5w17: the countdown's row deleted).
    func testTheCountdownItselfSaysCheckingICloud() async throws {
        let phone = try await quietPhone()
        phone.settings.gracePeriodSeconds = 60
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        let screen = try layOut(arming(phone))
        defer { screen.close(); gate.open() }
        phone.engine.beginArming()
        let out = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(out, "the save is out")
        phone.engine.confirmGuidedAccessAndStartGrace()
        let countdown = await Item265Rig.waitUntil(timeout: 3) {
            !screen.recorder.shown.contains(ArmCheck.heading) && screen.recorder.shown.contains(DisarmTip.countdownReminder)
        }
        XCTAssertTrue(countdown, "the countdown in front: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains(Self.checking), "\(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    // MARK: - f5w18: an unknown battery level

    /// An unknown level (-1) while unplugged is not a low battery. A guard against astra's mutation (f5w18: no lower
    /// bound).
    func testAnUnknownBatteryLevelUnpluggedIsNotLow() {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        phone.engine.batteryForTesting = { (-1, .unplugged) }
        XCTAssertFalse(ArmCheck.lines(phone.engine.armCheckInput).contains { $0.text == Self.lowBattery })
        phone.engine.batteryForTesting = { (0.2, .unplugged) }
        XCTAssertTrue(ArmCheck.lines(phone.engine.armCheckInput).contains { $0.text == Self.lowBattery }, "the control")
    }

    // MARK: - f5w6, f5w8 and f5w15: Home's line after an interrupted armed session

    /// An armed session's marker left behind, as a kill leaves it, and no recent recovery.
    private func plantAKilledArmedSession() {
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
    }

    /// An engine launched on fresh settings and `store`, the Pro check not yet answered (an owed re-arm waits for it).
    private func launch(store: EventStore = EventStore()) -> (MonitoringEngine, ProEntitlements) {
        let settings = AppSettings()
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.enabledSensors = [.touch, .motion]
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store,
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return (engine, entitlements)
    }

    private func home(_ engine: MonitoringEngine, _ entitlements: ProEntitlements) -> some View {
        HomeView()
            .environmentObject(engine)
            .environmentObject(engine.settings)
            .environmentObject(engine.cloud)
            .environmentObject(engine.eventStore)
            .environmentObject(entitlements)
            .environment(\.scenePhase, .active)
    }

    private func interruptions(_ store: EventStore) -> [Event] { store.events.filter { $0.interrupted == true } }

    /// A launch after a kill: the recovery's record in the log and Home's line with its last sentence; then newer status
    /// entries past the log's limit remove the record, and the line goes on without that sentence (f5w6). Red: the
    /// sentence stays.
    func testHomesLineNamesTheRecordOnlyWhileTheLogHasIt() async throws {
        plantAKilledArmedSession()
        let (engine, entitlements) = launch()
        let recorded = await Item265Rig.waitUntil(timeout: 3) { !self.interruptions(engine.eventStore).isEmpty }
        XCTAssertTrue(recorded, "the recovery's record")
        let with = try await shownOnScreen(home(engine, entitlements), until: { $0.contains(Self.interrupted) }).shown
        XCTAssertFalse(with.contains(Self.interruptedShort), "\(with)")
        for _ in 0...EventStore.maxAuditEvents {   // newer status entries: the limit removes the oldest, the record
            engine.eventStore.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "pinChanged"))
        }
        XCTAssertTrue(interruptions(engine.eventStore).isEmpty, "the limit removed the record")
        let without = try await shownOnScreen(home(engine, entitlements),
                                              until: { $0.contains(Self.interruptedShort) }).shown
        XCTAssertFalse(without.contains(Self.interrupted), "\(without)")
    }

    /// The record Home's line names removed by the log's limit while another interruption's record stays: the line goes
    /// on without its last sentence, as the log no longer has the record it named. A guard against astra's mutation
    /// (f5v15: any interruption taken for the named one).
    func testHomesLineGoesShortWhenItsRecordGoesThoughAnotherInterruptionStays() async throws {
        plantAKilledArmedSession()
        let (engine, entitlements) = launch()
        let noted = await Item265Rig.waitUntil(timeout: 3) {
            engine.interruptedSessionRecord != nil && !self.interruptions(engine.eventStore).isEmpty
        }
        XCTAssertTrue(noted, "the recovery's record, named")
        let named = try XCTUnwrap(engine.interruptedSessionRecord)
        engine.eventStore.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending,
                                    interrupted: true))   // another interruption, newer than the named one
        var added = 0
        while engine.eventStore.events.contains(where: { $0.id == named }), added <= EventStore.maxAuditEvents {
            engine.eventStore.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "pinChanged"))
            added += 1
        }
        XCTAssertFalse(engine.eventStore.events.contains { $0.id == named }, "the limit removed the named record")
        XCTAssertFalse(interruptions(engine.eventStore).isEmpty, "another interruption's record stays")
        let shown = try await shownOnScreen(home(engine, entitlements),
                                            until: { $0.contains(Self.interruptedShort) }).shown
        XCTAssertFalse(shown.contains(Self.interrupted), "\(shown)")
    }

    /// The recovery's record lost with the log's writes (neither the log nor the journal could take it), then a relaunch:
    /// Home's line without its last sentence (f5w6). Red: the sentence, with no record in the log.
    func testARecordTheLogCouldNotSaveIsNotPromisedAfterARelaunch() async throws {
        plantAKilledArmedSession()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("events.journal"))   // a journal that is there, which then cannot be opened
        let switches = EventStore.SwitchesForTesting()
        switches.logSaveFails = true
        switches.journalOpenFails = true
        let store = EventStore(switchesForTesting: switches)
        let (engine, _) = launch(store: store)
        let recorded = await Item265Rig.waitUntil(timeout: 3) { !self.interruptions(store).isEmpty }
        XCTAssertTrue(recorded, "the record, in memory only")
        XCTAssertTrue(engine.recoveredInterruptedSession)
        store.drainIOForTesting()   // Malinois stops; the next launch's store, with no failing writes, reads the disk
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.pendingReArmKey)   // its owed re-arm ran meanwhile
        let (next, entitlements) = launch()
        entitlements.resolveForTesting(as: .trial)
        let again = await Item265Rig.waitUntil(timeout: 3) { next.recoveredInterruptedSession }
        XCTAssertTrue(again, "the line, after the relaunch")
        XCTAssertTrue(interruptions(next.eventStore).isEmpty, "no record in the log")
        let shown = try await shownOnScreen(home(next, entitlements), until: { $0.contains(Self.interruptedShort) }).shown
        XCTAssertFalse(shown.contains(Self.interrupted), "\(shown)")
    }

    /// The recovery's record saved, then a plain relaunch: Home's line still names the record the log has, with its last
    /// sentence (f5w6). A test of the round's own change: a later launch restores the record with the line.
    func testAfterARelaunchHomesLineStillNamesTheRecordTheLogHas() async throws {
        plantAKilledArmedSession()
        let (engine, _) = launch()
        let noted = await Item265Rig.waitUntil(timeout: 3) {
            !self.interruptions(engine.eventStore).isEmpty && engine.interruptedSessionRecord != nil
        }
        XCTAssertTrue(noted, "the recovery's record, noted")
        engine.eventStore.drainIOForTesting()   // on the disk
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.pendingReArmKey)   // its owed re-arm ran meanwhile
        let (next, entitlements) = launch()
        entitlements.resolveForTesting(as: .trial)
        let again = await Item265Rig.waitUntil(timeout: 3) {
            next.recoveredInterruptedSession && !self.interruptions(next.eventStore).isEmpty
        }
        XCTAssertTrue(again, "the line, and the record read from the disk, after the relaunch")
        let shown = try await shownOnScreen(home(next, entitlements), until: { $0.contains(Self.interrupted) }).shown
        XCTAssertFalse(shown.contains(Self.interruptedShort), "\(shown)")
    }

    /// A lapse logged as the armed session went to the background, then a kill: the recovery writes no second record, and
    /// Home's line names the lapse's record. A guard at the red commit, where the line named a record whatever the log
    /// had; with the round, the line is tied to the lapse's record.
    func testALapseLoggedBeforeAKillIsTheRecordHomesLineNames() async throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        let armed = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed }
        XCTAssertTrue(armed, "the armed screen")
        phone.engine.handleEnteredBackground()   // the lapse's record, and its flag
        XCTAssertEqual(interruptions(phone.store).count, 1, "the lapse's record")
        phone.store.drainIOForTesting()
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
        let (next, entitlements) = launch()   // the kill: the armed marker is still there
        let recovered = await Item265Rig.waitUntil(timeout: 3) { next.recoveredInterruptedSession }
        XCTAssertTrue(recovered, "the recovery ran")
        await settle()
        XCTAssertEqual(interruptions(next.eventStore).count, 1, "no second record")
        let shown = try await shownOnScreen(home(next, entitlements), until: { $0.contains(Self.interrupted) }).shown
        XCTAssertFalse(shown.contains(Self.interruptedShort), "\(shown)")
        _ = entitlements
    }

    /// After a kill: the automatic re-arm, the owner's disarm on its stop pad, then a plain relaunch: Home's line again. A
    /// guard against astra's mutation (f5w15: the saved line cleared at the automatic re-arm).
    func testTheLineOutlivesTheAutomaticReArmADisarmAndARelaunch() {
        plantAKilledArmedSession()
        let (engine, entitlements) = launch()
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { engine.state == .arming }, timeout: 5), "the owed re-arm counts down")
        XCTAssertTrue(engine.armWasAutoRecovered, "the automatic re-arm")
        engine.disarm()   // the owner's PIN on the stop pad
        let (next, nextEntitlements) = launch()   // nothing removed: a plain launch
        nextEntitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { next.recoveredInterruptedSession }, timeout: 3), "the line again")
    }

    /// Preferences edited by hand to put a "yes" text, or the number 1, under the line's saved key, with no armed
    /// session's marker and no record: a launch shows no line, as the key is read only as a stored true or false (f5w8).
    /// The control: a stored true still shows it. Red: the text and the number read as true, and the line shown.
    func testAYesTextUnderTheLinesKeyBringsNoLineBack() {
        for edited: Any in ["yes", 1] {
            storeAloneUnderTheLinesKey(edited)
            let (engine, entitlements) = launch()
            entitlements.resolveForTesting(as: .trial)
            Item265ArmingRig.pump(until: { engine.recoveredInterruptedSession }, timeout: 1)
            XCTAssertFalse(engine.recoveredInterruptedSession, "\(edited) under the key is not a stored true")
        }
        storeAloneUnderTheLinesKey(true)
        let (engine, entitlements) = launch()
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { engine.recoveredInterruptedSession }, timeout: 3), "the control")
    }

    /// `value` alone under the line's saved key: the key emptied first, so the value stored before cannot stand in for it
    /// (at 300f6e31, true stored over the number 1 did not show the line in the simulator).
    private func storeAloneUnderTheLinesKey(_ value: Any) {
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.interruptedSessionNoticeKey)
        UserDefaults.standard.set(value, forKey: MonitoringEngine.interruptedSessionNoticeKey)
    }

    // MARK: - f5w14: the Pro, first-run and welcome rows, as drawn

    /// The Pro screen's row for the other devices, read on the laid-out screen. Red: its words not drawn where a test can
    /// read them.
    func testTheProScreenDrawsTheOtherDevicesRow() throws {
        let detail = try XCTUnwrap(PaywallView.benefits.first { $0.feature == .crossDevicePush }).detail
        let shown = try shownOnScreen(PaywallView().environmentObject(ProEntitlements(resolvedAs: .trial)),
                                      in: CGSize(width: 402, height: 2_000)).shown
        XCTAssertTrue(shown.contains(detail), "\(shown)")
    }

    /// The first run's iCloud step, read on the laid-out screen. A guard: it is drawn where a test can read it already.
    func testTheFirstRunStepDrawsItsText() throws {
        let phone = Item265ArmingRig.phone()
        let shown = try shownOnScreen(FirstRunVerificationView(onDone: {}).environmentObject(phone.engine),
                                      in: CGSize(width: 402, height: 2_000)).shown
        XCTAssertTrue(shown.contains(FirstRunVerification.text), "\(shown)")
    }

    /// The trial welcome's row for the other devices, read on the laid-out screen. Red: its words not drawn where a test
    /// can read them.
    func testTheTrialWelcomeDrawsTheOtherDevicesRow() throws {
        let shown = try shownOnScreen(TrialWelcomeView(onDismiss: {}).environmentObject(ProEntitlements(resolvedAs: .trial)),
                                      in: CGSize(width: 402, height: 2_000)).shown
        XCTAssertTrue(shown.contains(TrialWelcomeView.proRows[1].2), "\(shown)")
    }

    // MARK: - Laying out a screen that stays up

    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}

/// The device probe's decisions (BACKLOG 276's f5w10 to f5w12), checked on the simulator, where the probe's own class
/// runs no test. Red at the round's first commit against the probe's rules as they were.
@MainActor
final class Item276ProbeRulesTests: XCTestCase {
    private typealias Rules = Neon5ProbeRules
    private static let id = "malinois-probe-neon5-sub"

    /// f5w10: the ID counts as gone only when iCloud says so: the lookup's "no such item", or a list read in full that
    /// lacks it; a lookup that failed otherwise, with no list, leaves it unknown. Red: gone whenever the lookup found none.
    func testTheProbesIDIsGoneOnlyWhenICloudSaysSo() {
        let missing = CKError(.unknownItem), offline = CKError(.networkFailure)
        XCTAssertEqual(Rules.presence(lookupFound: false, lookupError: missing, list: nil, id: Self.id), .gone)
        XCTAssertEqual(Rules.presence(lookupFound: false, lookupError: offline, list: nil, id: Self.id), .unknown)
        XCTAssertEqual(Rules.presence(lookupFound: false, lookupError: offline, list: ["another"], id: Self.id), .gone)
        XCTAssertEqual(Rules.presence(lookupFound: false, lookupError: offline, list: [Self.id], id: Self.id), .present)
        XCTAssertEqual(Rules.presence(lookupFound: false, lookupError: missing, list: [Self.id], id: Self.id), .present)
        XCTAssertEqual(Rules.presence(lookupFound: true, lookupError: nil, list: nil, id: Self.id), .present)
    }

    /// f5w10: the cleanup is tried again while the ID is not confirmed gone, up to its limit. Red: never again.
    func testTheCleanupIsTriedAgainUntilTheIDIsConfirmedGone() {
        XCTAssertFalse(Rules.triesCleanupAgain(after: .gone, attempt: 1, limit: 3))
        XCTAssertTrue(Rules.triesCleanupAgain(after: .unknown, attempt: 1, limit: 3))
        XCTAssertTrue(Rules.triesCleanupAgain(after: .present, attempt: 2, limit: 3))
        XCTAssertFalse(Rules.triesCleanupAgain(after: .present, attempt: 3, limit: 3), "the limit")
    }

    /// f5w11: a wrong shape counts as made only when iCloud took it and it reads back as that wrong shape. Red: made
    /// whenever iCloud took the save.
    func testAWrongShapeCountsOnlyWhenItReadsBackAsMade() {
        let wrong = shape(firesOnNewRecordOnly: false), right = shape(firesOnNewRecordOnly: true)
        XCTAssertEqual(Rules.setup(madeError: nil, readBack: wrong, wrong: wrong), .made)
        XCTAssertEqual(Rules.setup(madeError: CKError(.invalidArguments), readBack: nil, wrong: wrong), .inconclusive)
        XCTAssertEqual(Rules.setup(madeError: nil, readBack: nil, wrong: wrong), .inconclusive, "nothing read back")
        XCTAssertEqual(Rules.setup(madeError: nil, readBack: right, wrong: wrong), .inconclusive, "another shape read back")
    }

    /// f5w11: shapes left inconclusive are out of the count. Red: counted.
    func testTheTallyLeavesInconclusiveShapesOut() {
        let tally = Rules.tally([.probed(inPlace: true, deleteThenSave: true), .inconclusive,
                                 .probed(inPlace: false, deleteThenSave: true)])
        XCTAssertEqual(tally, Rules.Tally(inPlace: 1, deleteThenSave: 2, probed: 2, inconclusive: 1))
    }

    /// f5w12: a step returns at its limit though its call ignores cancellation. Red: it waited for the call's end.
    func testAStepReturnsAtItsLimitWhenItsCallIgnoresCancellation() async {
        let clock = ContinuousClock()
        let started = clock.now
        let result = await Rules.withLimit(seconds: 0.2) { () async throws -> Int in
            await Self.waitIgnoringCancellation(seconds: 2)
            return 1
        }
        XCTAssertLessThan(clock.now - started, .seconds(1), "returned at its limit, not at the call's end")
        guard case .failure(let error) = result else { return XCTFail("an answer before the call ended") }
        XCTAssertTrue(error is Rules.NoAnswer, "\(error)")
    }

    /// A wait that its task's cancellation does not end, as a CloudKit call before iOS 27 is not.
    nonisolated private static func waitIgnoringCancellation(seconds: TimeInterval) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { cont.resume() }
        }
    }

    private func shape(firesOnNewRecordOnly: Bool) -> CloudExfiltrator.Shape {
        CloudExfiltrator.Shape(isQuery: true, recordType: "TamperEvent", matchesEveryRecord: true,
                               firesOnNewRecordOnly: firesOnNewRecordOnly, scopedToAZone: false)
    }
}
