//
//  Item290NewKindsTests.swift
//  MalinoisTests
//
//  The twenty-one kinds of status entry that 1.18 adds (ADR 0132): their approved words, letter for letter, and what each does on Home, on a full
//  log and in iCloud. Nothing writes one yet: the entries come with the features they belong to. The table of every kind
//  (`Item290RecordTableTests`) has each answer too, made by the app's code; here they are written by hand, as they were ruled.
//  Written before the kinds, red at that commit unless marked a guard.
//

import CloudKit
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290NewKindsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NewKinds")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private struct Kind {
        let text: String
        let words: String
        let icon: String
        var isNew = false
        init(_ text: String, _ words: String, _ icon: String, isNew: Bool = false) {
            (self.text, self.words, self.icon, self.isNew) = (text, words, icon, isNew)
        }
    }

    /// The kinds as they were ruled. Those with a value stand with one of theirs.
    private static let ruled: [Kind] = [
        Kind("timeAway.9.3840", "Malinois left the screen 9 times while armed: 1 h 4 min not watched in all", "eye"),
        Kind("timeAwayBeforeStop.9.3840", "Malinois left the screen 9 times before it stopped: at least 1 h 4 min not watched in all", "eye"),
        Kind("visionNoPictures", "Vision tripwire unavailable while armed: the camera ran, but Vision got no pictures from it", "eye.slash"),
        Kind("soundUnavailableRepeatedly", "Sound tripwire unavailable more than once while armed, for 30 s or more in all", "mic.slash"),
        Kind("visionUnavailableRepeatedly", "Vision tripwire unavailable more than once while armed, for 30 s or more in all", "eye.slash"),
        Kind("biometricRefused.log", "Face or finger not recognized when opening the Event Log", "exclamationmark.lock", isNew: true),
        Kind("biometricRefused.test", "Face or finger not recognized when opening Test sensors", "exclamationmark.lock", isNew: true),
        Kind("settingSet.cameraPosition.rear", "“Which camera” set to Rear (face-down) in Settings", "slider.horizontal.3"),
        Kind("settingSet.captureMode.photo", "Capture mode set to Single photo (low data) in Settings", "slider.horizontal.3"),
        Kind("settingOff.clipAudio", "Record audio in clips switched off in Settings", "slider.horizontal.3"),
        Kind("iCloudOffOrSignedOut", "iCloud off or signed out: uploads and iCloud alerts wait until it is back", "icloud.slash", isNew: true),
        Kind("iCloudAvailableAgain", "iCloud available again", "icloud"),
        Kind("sirenInterrupted", "The siren was interrupted during an alert: a call or another app took the audio", "speaker.slash"),
        Kind("sirenInterruptedNoCause", "The siren was interrupted during an alert", "speaker.slash"),   // ruled 2026-12-28
        Kind("armingLeftUntouched", "Arming stopped: the “Before you arm” screen was left untouched for a minute", "xmark.shield"),
        Kind("iCloudMediaPurgeStopped.6",
             "Malinois was stopped while deleting full photos and clips older than 6 months from iCloud: some may be gone", "trash"),
        Kind("iCloudAlertsOff",
             "iCloud alerts were off, though Cross-device alerts is on here: another of your devices may have turned them off", "bell.slash", isNew: true),
        Kind("iCloudAlertsPartlyOff",
             "Some iCloud alerts were off, though Cross-device alerts is on here: another of your devices may have turned them off",
             "bell.slash", isNew: true),
        Kind("eventsNotSaved", "Some earlier events couldn't be saved and may be missing from the log", "externaldrive.badge.exclamationmark", isNew: true),
        Kind("iCloudMediaPurgeUnconfirmed.6",
             "iCloud didn't confirm deleting full photos and clips older than 6 months: some may be gone", "trash"),
        Kind("newSigningKey",
             "Malinois has a new signing key. That is normal after a move to a new iPhone or a restore from a backup. If you did neither, "
                + "someone may have restored this iPhone.", "signature", isNew: true),
    ]

    private static func entry(_ kind: String, _ n: Int = 0) -> Event {
        let time = Date(timeIntervalSinceNow: TimeInterval(n) - 100_000)
        return Event(startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
    }

    // MARK: - The words

    /// The approved words, whole on the row at every text size, and the symbol. Red: "Status entry this version of Malinois does not
    /// recognize", cut to one line, with the sign of a camera.
    func testEachSaysTheApprovedWordsWhole() {
        XCTAssertEqual(Self.ruled.count, 21)
        for kind in Self.ruled {
            let entry = Self.entry(kind.text)
            XCTAssertEqual(entry.sensorSummary, kind.words)
            XCTAssertNil(EventRow.summaryLineLimit(for: entry), "every word shown: \(kind.text)")
            XCTAssertEqual(EventRow.placeholderIcon(for: kind.text), kind.icon, kind.text)
            XCTAssertNotNil(UIImage(systemName: kind.icon), "a symbol that this iOS has: \(kind.icon)")
            XCTAssertNil(EventRow.summaryColor(for: entry), "none is red: \(kind.text)")
            XCTAssertEqual(entry.shareSentence(timestamp: "Dec 26"), "Malinois log entry on Dec 26: \(kind.words)" + (kind.words.hasSuffix(".") ? "" : "."))
        }
    }

    /// The other values: each camera and each way to capture under the name that Settings has, the clips' sound switched on, one month, and a time
    /// under an hour to the second. Red: not recognized.
    func testTheOtherValuesHaveTheirWords() {
        let words = [
            "settingSet.cameraPosition.front": "“Which camera” set to Front (face-up) in Settings",
            "settingSet.cameraPosition.auto": "“Which camera” set to Auto (Rear when face down) in Settings",
            "settingSet.cameraPosition.both": "“Which camera” set to Both (multi-cam) in Settings",
            "settingSet.captureMode.clip": "Capture mode set to 3-second clip in Settings",
            "settingSet.captureMode.clip5": "Capture mode set to 5-second clip in Settings",
            "settingSet.captureMode.untilClear": "Capture mode set to Until clear (up to 2 min) in Settings",
            "settingOn.clipAudio": "Record audio in clips switched on in Settings",
            "timeAway.6.252": "Malinois left the screen 6 times while armed: 4 min 12 s not watched in all",
            "timeAwayBeforeStop.12.45": "Malinois left the screen 12 times before it stopped: at least 45 s not watched in all",
            "iCloudMediaPurgeStopped.1":
                "Malinois was stopped while deleting full photos and clips older than 1 month from iCloud: some may be gone",
            "iCloudMediaPurgeUnconfirmed.1": "iCloud didn't confirm deleting full photos and clips older than 1 month: some may be gone",
        ]
        for (kind, said) in words { XCTAssertEqual(Self.entry(kind).sensorSummary, said) }
    }

    // MARK: - iCloud and the alerts

    /// Each reaches the logs of the owner's other devices as it was written, and alerts none of them, nor the Apple Watch. Red: iCloud's reader
    /// refuses it.
    func testEachReachesTheOtherDevicesLogsAndAlertsNobody() {
        for kind in Self.ruled {
            let entry = Self.entry(kind.text)
            let copy = CloudExfiltrator.stateEvent(from: CloudExfiltrator.makeStateRecord(entry, kind: kind.text, deviceName: "iPhone Air"))
            XCTAssertEqual(copy?.stateChange, kind.text)
            XCTAssertEqual(copy?.sensorSummary, kind.words)
            XCTAssertFalse(entry.staysByItsKind, kind.text)
            // The one question that both ask, iCloud's alert and the Watch's; the table asks each of them.
            XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind.text), "no alert: \(kind.text)")
        }
    }

    // MARK: - Home

    /// Home's button counts seven of them until they are read: somebody tried to get in, evidence may not have got out, some is missing, or the
    /// signing key is a new one. "iCloud available again" is not among them. Red: none counted.
    func testHomesButtonCountsTheOnesThatWereRuledNew() {
        for kind in Self.ruled {
            XCTAssertEqual(EventStore.newRecordCount(in: [Self.entry(kind.text)], seen: []), kind.isNew ? 1 : 0, kind.text)
        }
        XCTAssertEqual(Self.ruled.filter(\.isNew).count, 7)
    }

    // MARK: - A full log

    /// The log an earlier start left, `oldestFirst`, all of it seen, read by a new store.
    private func store(oldestFirst rows: [Event]) throws -> EventStore {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(rows.reversed())).write(to: folder.appendingPathComponent("events.json"))
        let store = EventStore()
        store.markAllSeen()
        XCTAssertEqual(store.events.count, rows.count, "read whole - a control")
        return store
    }

    private func kept(_ entries: [Event], in store: EventStore) -> [Bool] {
        entries.map { entry in store.events.contains { $0.id == entry.id } }
    }

    /// A full log, all of it read, then `entries`, then a hundred and fifty countdowns that somebody started and cancelled, which needs no PIN.
    private func afterAFlood(of entries: [Event]) throws -> EventStore {
        let store = try store(oldestFirst: (0..<EventStore.maxAuditEvents).map { Self.entry("armingCancelled", $0) })
        for entry in entries { store.add(entry) }
        for n in 0..<150 { store.add(Self.entry("armingInterrupted", 2_000 + n)) }
        XCTAssertEqual(store.events.count, EventStore.maxAuditEvents, "a full log - a control")
        return store
    }

    /// What says that evidence is gone or did not get out, or that somebody tried to get in, stays on a full log until somebody has read it; the
    /// others give way as today's do. Read, each goes in its turn. Red: a hundred cancelled countdowns took all of them. The clean-up that was never
    /// confirmed isn't among those that stay here: it shares the place of the one before it that was cut off (`testCleanUpsThatWereCutOffShareOnePlace`).
    func testWhatSaysThatSomethingIsGoneStaysUntilItIsRead() throws {
        let stays: Set = ["timeAway.9.3840", "timeAwayBeforeStop.9.3840", "biometricRefused.log", "biometricRefused.test", "iCloudOffOrSignedOut",
                          "iCloudMediaPurgeStopped.6", "iCloudAlertsOff", "iCloudAlertsPartlyOff", "eventsNotSaved"]
        let entries = Self.ruled.enumerated().map { Self.entry($1.text, 1_000 + $0) }
        let store = try afterAFlood(of: entries)
        for (entry, isKept) in zip(entries, kept(entries, in: store)) {
            XCTAssertEqual(isKept, stays.union(["newSigningKey"]).contains(entry.stateChange ?? ""), entry.stateChange ?? "")
        }
        store.markAllSeen()
        for n in 0..<EventStore.maxAuditEvents { store.add(Self.entry("armingInterrupted", 5_000 + n)) }
        XCTAssertEqual(kept(entries, in: store).filter { $0 }.count, 0, "read, they go in their turn")
    }

    /// The tries to get in have ten places, and what says that something is gone ten of its own: ten wrong PINs take none of a summary's,
    /// and ten summaries none of a wrong PIN's. Of each the first ten stay. Red: no summary stayed.
    func testNeitherSortTakesTheOthersPlaces() throws {
        let tries = (0..<12).map { Self.entry(WrongPINPad.log.kind, 1_000 + $0) }
        let summaries = (0..<12).map { Self.entry("timeAwayBeforeStop.\($0 + 6).3840", 1_100 + $0) }
        let store = try afterAFlood(of: tries + summaries)
        let firstTen = Array(repeating: true, count: 10) + [false, false]
        XCTAssertEqual(kept(tries, in: store), firstTen)
        XCTAssertEqual(kept(summaries, in: store), firstTen)
    }

    /// What needs no PIN and would stand there again and again with the same words takes one place, however often it comes: ten refused faces
    /// leave the wrong PIN after them its own, which says more clearly that somebody tried. Every wrong PIN has a place, up to ten.
    /// Red: the ten refused faces had all ten.
    func testRefusedFacesShareThePlacesOfTheWrongPINs() throws {
        let faces = (0..<10).map { Self.entry("biometricRefused.log", 1_000 + $0) }, pin = Self.entry(WrongPINPad.log.kind, 1_010)
        let store = try afterAFlood(of: faces + [pin])
        XCTAssertEqual(kept(faces, in: store), [true] + Array(repeating: false, count: 9), "the first alone")
        XCTAssertEqual(kept([pin], in: store), [true])
        TestIsolation.tearDown()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NewKinds")
        let one = ["biometricRefused.log", "biometricRefused.test", "settingOff.biometricUnlock.changed"].enumerated().map { Self.entry($1, 1_000 + $0) }
        let pins = (0..<9).map { Self.entry(WrongPINPad.log.kind, 1_100 + $0) }
        let mixed = try afterAFlood(of: one + pins)
        XCTAssertEqual(kept(one, in: mixed), [true, true, true], "each of the three has its own first")
        XCTAssertEqual(kept(pins, in: mixed), Array(repeating: true, count: 7) + [false, false], "ten in all")
    }

    /// What 1.17 already wrote when evidence was gone or may not have got out, and when somebody changed the faces or fingers enrolled, stays on
    /// a full log until it is read: each by itself, with a hundred and fifty countdowns after it. Red: they pushed it out unread.
    func testTheOlderEntriesThatSayThatSomethingIsGoneStayToo() throws {
        let kinds = ["iCloudCopiesMissing.12", "iCloudCopiesMissing.12.backupOff", "iCloudDataReset", "iCloudAccountChanged",
                     "iCloudAccountChangedBackupOff", "restoredFromBackup.1772000000", "unsyncedRemoved", "sessionRecordsRemoved",
                     "signaturesMissing", "signedRecordsGone.3", "iCloudUnreachable", "settingOff.biometricUnlock.changed"]
        for kind in kinds {
            let entry = Self.entry(kind, 1_000)
            XCTAssertEqual(kept([entry], in: try afterAFlood(of: [entry])), [true], kind)
            TestIsolation.tearDown()
            TestIsolation.setUp(folderPrefix: "MalinoisItem290NewKinds")
        }
    }

    /// The same words again and again take one of the ten places, so that a warning of another kind after them has its own. Other words, as
    /// another number of events missing, are another warning; and each line on signed records that are gone has its place, whatever it says.
    /// Red: no such entry had a place, or, of alerts off and events not saved, each had one.
    func testTheSameWarningAgainAndAgainTakesOnePlace() throws {
        for kind in ["unsyncedRemoved", "iCloudUnreachable", "iCloudDataReset", "iCloudAlertsOff", "iCloudAlertsPartlyOff", "eventsNotSaved",
                     "iCloudMediaPurgeStopped.6", "iCloudMediaPurgeUnconfirmed.6"] {
            let again = (0..<12).map { Self.entry(kind, 1_000 + $0) }, other = Self.entry("signaturesMissing", 1_100)
            let store = try afterAFlood(of: again + [other])
            XCTAssertEqual(kept(again, in: store), [true] + Array(repeating: false, count: 11), kind)
            XCTAssertEqual(kept([other], in: store), [true], "\(kind): the other warning after them")
            TestIsolation.tearDown()
            TestIsolation.setUp(folderPrefix: "MalinoisItem290NewKinds")
        }
        let each = ["iCloudCopiesMissing.12", "iCloudCopiesMissing.13", "signedRecordsGone.3", "signedRecordsGone.3"].enumerated()
            .map { Self.entry($1, 1_000 + $0) }
        XCTAssertEqual(kept(each, in: try afterAFlood(of: each)), [true, true, true, true])
    }

    /// Clean-ups of iCloud that were cut off or never confirmed share one place, whatever age was chosen: whoever has the PIN could otherwise take eight
    /// of the ten with the four ages, and the total of the time nobody watched after them would go unread. Red: each age had a place of its own.
    func testCleanUpsThatWereCutOffShareOnePlace() throws {
        let cutOff = [1, 3, 6, 12].flatMap { ["iCloudMediaPurgeStopped.\($0)", "iCloudMediaPurgeUnconfirmed.\($0)"] }.enumerated().map { Self.entry($1, 1_000 + $0) }
        let others = ["signaturesMissing", "iCloudUnreachable", "timeAway.9.3840"].enumerated().map { Self.entry($1, 1_100 + $0) }
        let store = try afterAFlood(of: cutOff + others)
        XCTAssertEqual(kept(cutOff, in: store), [true] + Array(repeating: false, count: 7), "the first of them all")
        XCTAssertEqual(kept(others, in: store), [true, true, true], "and what came after them has its own")
    }

    /// While it can't be read which entries somebody has seen, none counts as seen, and both sorts have their places: a log read before the unlock
    /// loses no warning for that. Another device's copy has none. Known, one that was read gives its place to the next with the same words. A guard.
    func testWithTheSeenEntriesNotKnownNoneCountsAsSeen() {
        let read = Self.entry("iCloudOffOrSignedOut", 1), pin = Self.entry(WrongPINPad.log.kind, 2), next = Self.entry("iCloudOffOrSignedOut", 3)
        let copy = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: "timeAway.9.3840",
                         sourceDevice: "iPad")
        let log = [copy, next, pin, read]   // the newest first
        XCTAssertEqual(EventStore.unseenPins(log, seen: nil), [read.id, pin.id], "not known")
        XCTAssertEqual(EventStore.unseenPins(log, seen: [read.id]), [next.id, pin.id], "the first read")
        XCTAssertEqual(EventStore.unseenPins(log, seen: Set(log.map(\.id))), [], "all read")
    }

    /// iCloud can be switched off and on without a PIN. Whoever does it twenty times keeps one entry on a full log, the first, and the
    /// summary written after them still has its place. Red: neither stayed.
    func testICloudSwitchedOffAgainAndAgainKeepsOnePlace() throws {
        let off = (0..<20).map { Self.entry("iCloudOffOrSignedOut", 1_000 + $0) }, summary = Self.entry("timeAway.9.3840", 1_100)
        let store = try afterAFlood(of: off + [summary])
        XCTAssertEqual(kept(off, in: store), [true] + Array(repeating: false, count: 19))
        XCTAssertEqual(kept([summary], in: store), [true])
    }

    /// The two entries on a tripwire that failed again and again are written once and stand for all of its short gaps, so they stay while
    /// their armed session is live, past its first ten entries. Red: they went.
    func testTheEntriesThatStandForManyStayWhileArmed() {
        let session = UUID().uuidString
        func own(_ kind: String, _ n: Int) -> Event {
            var event = Self.entry(kind, n)
            event.armedSession = session
            return event
        }
        let first = (0..<12).map { own("covered", $0) }
        let many = ["soundUnavailableRepeatedly", "visionUnavailableRepeatedly"].enumerated().map { own($1, 100 + $0) }
        let others = ["visionNoPictures", "sirenInterrupted", "sirenInterruptedNoCause"].enumerated().map { own($1, 200 + $0) }
        let pins = EventStore.liveSessionPins((first + many + others).reversed(), liveSession: session)
        XCTAssertEqual(many.map { pins.contains($0.id) }, [true, true])
        XCTAssertEqual(others.map { pins.contains($0.id) }, [false, false, false])
        XCTAssertEqual(pins.count, 12, "and the first ten - a control")
    }
}
