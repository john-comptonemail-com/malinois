//
//  Item265ShareWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 3 (docs/design/arming-share-settings.md, section 3; ADR 0115): Share's sentence for a
//  record that the right PIN marked and for a signal loss is a log entry, never "detected tampering" (W10, W11), and
//  the event's screen shows the mark (W12), "Right PIN entered" since 1.18. The Mac verifier's half is Item265VerifierRecordTests. Written before the
//  change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item265ShareWordsTests: XCTestCase {
    private static let at = "Dec 5, 2026 at 2:15 PM"
    private static let mark = "while the phone was being disarmed. The log marks it Right PIN entered."
    static let screenMark = "Right PIN entered: recorded while the phone was being disarmed"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265ShareWords")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func record(_ sensors: [SensorType], marked: Bool = true, wrongPINs: Int? = nil, flood: Int? = nil,
                        seconds: Double? = nil) -> Event {
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(startDate: start, endDate: start, triggeredSensors: sensors)
        event.ownerAttributed = marked ? true : nil
        event.wrongPINCount = wrongPINs
        event.sustainedCount = flood
        if let seconds {
            event.primaryCamera = "front"
            event.primaryDuration = seconds
            event.mediaFilename = "clip.mov"
        }
        return event
    }

    /// The hold's own Touch record captured before the pad opened, a record made with the pad open, and a wrong PIN the
    /// correct one followed: a log entry naming the disarm, its clause and recording as today (W10, -1; the Motion
    /// tripwire's clause is today's "Device motion triggered"). Red: "Malinois detected tampering".
    func testAMarkedRecordIsALogEntryOfTheDisarm() {
        XCTAssertEqual(record([.touch]).shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): Touch triggered \(Self.mark)")
        XCTAssertEqual(record([.motion], seconds: 3).shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): Device motion triggered \(Self.mark) Recording: Front 3.0 s.")
        let typo = record([.touch], wrongPINs: 1)
        XCTAssertEqual(typo.shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): \(typo.shareClause) \(Self.mark)")
    }

    /// A signal loss, as the escalation writes it with and without its frame: what every such record shows (W11, -6).
    /// Red: "Malinois detected tampering on … - Signal loss triggered."
    func testASignalLossIsALogEntryOfASuspectedCut() throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion]; $0.jammingResponse = true }
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.escalate(.blackout, captureBlackoutFrame: true)
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.escalate(.blackout)
        let losses = phone.store.events.filter(\.isSignalLoss)
        XCTAssertEqual(losses.count, 2)
        for loss in losses {
            XCTAssertEqual(loss.shareSentence(timestamp: Self.at),
                           "Malinois log entry on \(Self.at): Signal loss: while armed, Malinois suspected its connection had been cut.")
        }
    }

    /// Somebody typed a wrong PIN while the camera was busy, and the photo came later: whoever gets the event must not take the person in it for the one who typed. So the
    /// sentence has the words that the event's screen has. Not without a photo here, and not where the photo came in time. Red: the time of the typing and the photo, and no
    /// word between.
    func testAPhotoThatCameLaterIsSharedWithThatWord() {
        var typed = record([.touch], marked: false, wrongPINs: 1)
        for reason in [CaptureFailureReason.cameraBusy, .interruptedByAnotherApp] {
            typed.captureFailure = reason.rawValue
            typed.mediaFilename = nil
            XCTAssertEqual(typed.shareSentence(timestamp: Self.at), "Malinois tamper event on \(Self.at) - \(typed.shareClause).", "no photo goes with it")
            typed.mediaFilename = "late.jpg"
            XCTAssertEqual(typed.shareSentence(timestamp: Self.at),
                           "Malinois tamper event on \(Self.at) - \(typed.shareClause). This photo was taken when the camera came back.", reason.rawValue)
        }
        typed.captureFailure = nil
        XCTAssertEqual(typed.shareSentence(timestamp: Self.at), "Malinois tamper event on \(Self.at) - \(typed.shareClause).", "it came in time")
    }

    /// The size limit took that photo, and its small picture is left: that one goes along, so the words do too. Red: they went with the photo.
    func testALatePhotosSmallPictureIsSharedWithThatWordToo() {
        var typed = record([.touch], marked: false, wrongPINs: 1)
        (typed.captureFailure, typed.mediaFilename, typed.thumbnailData) = (CaptureFailureReason.cameraBusy.rawValue, nil, Data([0xFF, 0xD8]))
        XCTAssertEqual(typed.shareSentence(timestamp: Self.at),
                       "Malinois tamper event on \(Self.at) - \(typed.shareClause). This photo was taken when the camera came back.")
    }

    /// A flood with tripwires, a wrong PIN, a tamper record, a status entry and an interruption read as before (controls).
    func testOtherRecordsReadAsBefore() {
        let flood = record([.motion, .touch], marked: false, flood: 4)
        XCTAssertTrue(flood.shareSentence(timestamp: Self.at).hasPrefix("Malinois tamper event on \(Self.at) - "))
        XCTAssertEqual(record([.motion], marked: false).shareSentence(timestamp: Self.at),
                       "Malinois tamper event on \(Self.at) - Device motion triggered.")
        let typo = record([.touch], marked: false, wrongPINs: 2)
        XCTAssertEqual(typo.shareSentence(timestamp: Self.at), "Malinois tamper event on \(Self.at) - \(typo.shareClause).")
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        let armed = Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: "armed")
        XCTAssertEqual(armed.shareSentence(timestamp: Self.at), "Malinois log entry on \(Self.at): Monitoring armed.")
        let lapse = Event(startDate: start, endDate: start, triggeredSensors: [], interrupted: true,
                          interruptionCause: "backgrounded")
        XCTAssertTrue(lapse.shareSentence(timestamp: Self.at).hasPrefix("Malinois log entry on \(Self.at): "))
    }

    /// The event's screen shows the mark under "Triggered by" (W12, -1); an unmarked record, none. Red: no line.
    func testTheEventsScreenShowsTheMark() throws {
        let phone = Item265ArmingRig.phone()
        func shown(_ event: Event) throws -> [String] {
            try shownOnScreen(NavigationStack { EventDetailView(event: event) }
                .environmentObject(phone.store)
                .environmentObject(phone.engine)).shown
        }
        XCTAssertTrue(try shown(record([.touch])).contains(Self.screenMark), "the mark")
        XCTAssertFalse(try shown(record([.touch], marked: false)).contains(Self.screenMark), "a control: unmarked")
    }

    /// In the Event Log only an entry made at a disarm with the right PIN has the mark "Right PIN entered". One nobody accounted for
    /// has none, whether its mark is missing, as on almost every entry, or says no. Otherwise a stranger's trip stands in the log
    /// as one that a disarm explains, and the owner passes over it (BACKLOG 290, the audit's 169). Red: "You (disarm)", though Malinois knows the PIN and
    /// not who typed it.
    func testTheLogsRowHasTheMarkOnlyWhereItIsSet() throws {
        var denied = record([.touch], marked: false)
        denied.ownerAttributed = false
        for (what, event, mark) in [("made at a disarm", record([.touch]), true), ("no mark", record([.touch], marked: false), false),
                                    ("a mark that says no", denied, false)] {
            let row = try shownOnScreen(EventRow(event: event)).shown
            XCTAssertEqual(row.contains("Right PIN entered"), mark, "\(what): \(row)")
            XCTAssertFalse(row.contains { $0.contains("You (") }, "\(what): \(row)")
        }
    }

    /// Its symbol is a key, the PIN's, and no person: Malinois doesn't know who typed it. Red: a person with a check mark.
    func testTheMarksSymbolIsAKey() {
        XCTAssertEqual(EventRow.rightPINSymbol, "key.fill")
    }

    /// Its row is drawn as strong as any other's: whoever knows the PIN is somebody its owner has to see. Red: at half strength.
    func testTheMarkedRowIsNotFaded() throws {
        /// The darkest that the row has on white, 0 for black.
        func darkest(_ event: Event) throws -> UInt8 {
            let renderer = ImageRenderer(content: EventRow(event: event).frame(width: 380).background(.white).environment(\.colorScheme, .light))
            let image = try XCTUnwrap(renderer.cgImage, "drawn")
            var pixels = [UInt8](repeating: 255, count: image.width * image.height)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return try XCTUnwrap(pixels.min())
        }
        let plain = try darkest(record([.touch], marked: false)), marked = try darkest(record([.touch]))
        XCTAssertLessThan(plain, 60, "a control: its time stands in black")
        XCTAssertEqual(Int(marked), Int(plain), accuracy: 10)
    }
}
