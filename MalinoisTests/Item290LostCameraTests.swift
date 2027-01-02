//
//  Item290LostCameraTests.swift
//  MalinoisTests
//
//  A capture of two cameras of which the size limit removed one camera's file with no copy left (ADR 0117, and ADR 0132's fact `camerasLost`): the event's screen
//  names the camera, its badge says "Record synced" for good, and no download is offered for a file that is nowhere. Until 1.18 nothing said so, and the event could
//  read "iCloud synced". On made-up events; what sets the fact is asked in Item290CameraMarkTests. Written before the lines, red at that commit unless marked a guard.
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item290LostCameraTests: XCTestCase {
    private static let frontLost = "The storage cap removed the front camera's full capture. No copy is available in iCloud."
    private static let rearLost = "The storage cap removed the rear camera's full capture. No copy is available in iCloud."
    private static let frontNotKnown = "The storage cap removed the front camera's full capture. It isn't known whether iCloud has a copy."
    private static let rearNotKnown = "The storage cap removed the rear camera's full capture. It isn't known whether iCloud has a copy."
    private static let wholeLost = "The storage cap removed the local full capture. No copy is available in iCloud."
    private static let wholeNotKnown = "The storage cap removed the local full capture. It isn't known whether iCloud has a copy."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LostCamera")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// An event of both cameras whose files the limit removed, the front's known to be in iCloud.
    private func event(_ change: (inout Event) -> Void = { _ in }) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion], primaryCamera: "front", secondaryCamera: "rear",
                          cloudSyncState: .synced)
        event.uploadedMedia = ["front"]
        change(&event)
        return event
    }

    /// Which lines stand in each case. Red: none for one camera.
    func testWhichCamerasLineStands() {
        func lines(_ change: (inout Event) -> Void) -> [String] { EventDetailView.removedCameraLines(of: event(change)).map(\.words) }
        XCTAssertEqual(lines { _ in }, [], "nothing is known to be missing")
        XCTAssertEqual(lines { $0.camerasLost = ["rear"] }, [Self.rearLost])
        XCTAssertEqual(lines { ($0.camerasLost, $0.uploadedMedia) = (["front", "rear"], nil) }, [Self.frontLost, Self.rearLost], "one after the other")
        XCTAssertEqual(lines { $0.mediaDiscardUnchecked = true }, [Self.rearNotKnown], "iCloud hasn't answered: the front's is there")
        XCTAssertEqual(lines { ($0.mediaDiscardUnchecked, $0.uploadedMedia) = (true, nil) }, [], "of neither anything is known: the whole capture's line stands")
        XCTAssertEqual(lines { ($0.mediaDiscardUnchecked, $0.secondaryCamera) = (true, nil) }, [], "a capture of one camera")
        XCTAssertEqual(lines { ($0.mediaDiscardUnchecked, $0.uploadedMedia, $0.camerasLost) = (true, nil, ["rear"]) }, [Self.frontNotKnown, Self.rearLost],
                       "the rear's was lost, and then iCloud's copy of the front's went too")
        XCTAssertEqual(lines { ($0.mediaDiscardUnchecked, $0.uploadedMedia, $0.secondaryMediaFilename) = (true, nil, "back.mov") }, [Self.frontNotKnown],
                       "a download brought the rear's alone")
        XCTAssertEqual(lines { ($0.camerasLost, $0.mediaDiscarded) = (["rear"], true) }, [], "then the front's was lost too: one line, for all")
        XCTAssertEqual(lines { ($0.camerasLost, $0.secondaryMediaFilename) = (["rear"], "back.mov") }, [], "a file of it is here")
        XCTAssertEqual(lines { ($0.camerasLost, $0.mediaFilename) = (["rear"], "downloaded.mov") }, [Self.rearLost], "the front's is here again")
    }

    /// Another device's clip was downloaded here, and its own iPhone then said that it is gone there and in iCloud. While it is here, nothing says under the picture that it
    /// was removed. Once the size limit has taken it, the line says so; the event stays another device's, with nothing to send and nothing to ask. Red: the line stood under
    /// the clip while it could be played.
    func testNoLineSaysThatAClipThatIsHereWasRemoved() async throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }, store = phone.store
        func lines(_ event: Event) throws -> [String] {
            let screen = try shownOnScreen(NavigationStack { EventDetailView(event: event) }.environmentObject(store).environmentObject(phone.engine)
                .environmentObject(phone.engine.cloud).environmentObject(phone.settings))
            XCTAssertTrue(screen.shown.contains("iCloud copy"), "the screen's facts are laid out - a control: \(screen.shown)")
            return screen.shown.filter { $0.contains("storage cap") }
        }
        try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
        try Data(repeating: 0xD8, count: 4_096).write(to: store.mediaDirectory.appendingPathComponent("downloaded.jpg"))
        let copy = event { ($0.mediaDiscarded, $0.uploadedMedia, $0.sourceDevice, $0.mediaFilename) = (true, nil, "Desk iPhone", "downloaded.jpg") }
        store.merge([copy])
        XCTAssertEqual(store.events.first { $0.id == copy.id }?.mediaFilename, "downloaded.jpg", "it is here - a control")
        XCTAssertEqual(try lines(copy), [])
        store.mediaBudgetForTesting = 10
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        let isTaken = await Item265Rig.waitUntil(timeout: 5) { store.events.first { $0.id == copy.id }?.storedCameraNames == [] }
        XCTAssertTrue(isTaken, "the limit takes it - a control")
        let after = try XCTUnwrap(store.events.first { $0.id == copy.id })
        XCTAssertEqual(try lines(after), [Self.wholeLost])
        XCTAssertNil(after.mediaDiscardUnchecked, "nothing is left to ask")
        XCTAssertEqual(after.cloudSyncState, .synced, "nor to send")
    }

    /// An older copy of the record can bring back the name of a file that the limit had taken. No file is there, so the loss is said all the same. Red: the name alone hid it.
    func testTheLossIsSaidWhereOnlyAFilesNameIsLeft() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }, store = phone.store
        let named = event { ($0.mediaDiscarded, $0.uploadedMedia, $0.sourceDevice, $0.mediaFilename) = (true, nil, "Desk iPhone", "gone.jpg") }
        store.merge([named])
        XCTAssertEqual(store.events.first { $0.id == named.id }?.mediaFilename, "gone.jpg", "the name is there - a control")
        XCTAssertNil(try? Data(contentsOf: store.mediaDirectory.appendingPathComponent("gone.jpg")), "and no file - a control")
        let screen = try shownOnScreen(NavigationStack { EventDetailView(event: named) }.environmentObject(store).environmentObject(phone.engine)
            .environmentObject(phone.engine.cloud).environmentObject(phone.settings))
        XCTAssertTrue(screen.shown.contains("iCloud copy"), "the screen's facts are laid out - a control: \(screen.shown)")
        XCTAssertEqual(screen.shown.filter { $0.contains("storage cap") }, [Self.wholeLost])
    }

    /// The badge: "Record synced", whatever a later upload brings, and "iCloud synced" for an event whose files are both there. Red: green, with one file lost.
    func testTheBadgeSpeaksOfTheRecordAlone() {
        XCTAssertTrue(event { $0.camerasLost = ["rear"] }.onlyItsRecordIsKnownSynced)
        XCTAssertTrue(event { ($0.camerasLost, $0.uploadedMedia) = (["rear"], ["front", "rear"]) }.onlyItsRecordIsKnownSynced)
        XCTAssertFalse(event { $0.uploadedMedia = ["front", "rear"] }.onlyItsRecordIsKnownSynced)
        XCTAssertFalse(event { $0.camerasLost = [] }.onlyItsRecordIsKnownSynced)
    }

    /// The download: offered for the front's file, which iCloud has, and not once that is here: the rear's is nowhere. Red: offered for good, and it could bring nothing.
    func testNoDownloadIsOfferedForALostFile() {
        XCTAssertTrue(event { $0.camerasLost = ["rear"] }.mayLackAFileHere, "the front's is in iCloud")
        XCTAssertFalse(event { ($0.camerasLost, $0.mediaFilename) = (["rear"], "downloaded.mov") }.mayLackAFileHere)
        XCTAssertTrue(event { $0.mediaFilename = "downloaded.mov" }.mayLackAFileHere, "the rear's may be there - a control")
    }

    /// The real screen: the camera's line and the badge, and in the other cases the whole capture's line alone, as before. Red: green, and no line.
    func testTheEventsScreenNamesTheCamera() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        func shown(_ change: (inout Event) -> Void) throws -> [String] {
            let screen = try shownOnScreen(NavigationStack { EventDetailView(event: event(change)) }
                .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.engine.cloud)
                .environmentObject(phone.settings))
            XCTAssertTrue(screen.shown.contains("iCloud copy"), "the screen's facts are laid out - a control: \(screen.shown)")
            return screen.shown.filter { $0.contains("storage cap") || $0.contains("synced") }
        }
        XCTAssertEqual(Set(try shown { $0.camerasLost = ["rear"] }), [Self.rearLost, "Record synced"])
        XCTAssertEqual(Set(try shown { $0.mediaDiscardUnchecked = true }), [Self.rearNotKnown, "Record synced"])
        XCTAssertEqual(Set(try shown { ($0.mediaDiscardUnchecked, $0.uploadedMedia) = (true, nil) }), [Self.wholeNotKnown, "Record synced"])
        XCTAssertEqual(Set(try shown { ($0.mediaDiscardUnchecked, $0.uploadedMedia, $0.camerasLost) = (true, nil, ["rear"]) }),
                       [Self.frontNotKnown, Self.rearLost, "Record synced"])
        XCTAssertEqual(Set(try shown { ($0.mediaDiscarded, $0.camerasLost, $0.uploadedMedia) = (true, ["rear"], nil) }), [Self.wholeLost, "Record synced"])
        XCTAssertEqual(Set(try shown { $0.uploadedMedia = ["front", "rear"] }), ["iCloud synced"])
    }
}
