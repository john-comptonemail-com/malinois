//
//  Item290NewFactsTests.swift
//  MalinoisTests
//
//  The seven facts that 1.18 adds to a record (ADR 0132). Each is signed only on the records that have it, after every fact there was and in
//  one fixed order, so no record made before it is signed again. Nothing sets one yet: they come with the features they belong to. Written
//  before the facts were signed, red at that commit unless marked a guard. The seventh, `armedOnBattery`, came with the large review (2026-12-29), red by itself.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290NewFactsTests: XCTestCase {
    /// The seven, in the order they are signed in. A ZIP that was shared has them under these names, so neither may ever change.
    private static let names = ["soundHadNoReadings", "visionHadNoCamera", "armedByItself", "volumeWentBelowHalf", "visionWatchedTheMove",
                                "camerasLost", "armedOnBattery"]

    private func record(_ sensors: [SensorType] = [], kind: String? = nil, _ change: (inout Event) -> Void = { _ in }) -> Event {
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(id: TableRecords.id, startDate: start, endDate: start, triggeredSensors: sensors, stateChange: kind)
        change(&event)
        return event
    }

    /// With every fact that can stand at the end set at once, so that the whole order shows; no real record has them all.
    private func withEverything(_ event: Event) -> Event {
        var full = event
        full.visionReferenceTakenAt = event.startDate
        (full.motionJoltBarMicroG, full.motionSensitivity, full.motionReadings, full.coverCount) = (94_243, "medium", 1, 7)
        full.persistentNoise = true
        (full.soundHadNoReadings, full.visionHadNoCamera, full.armedByItself) = (true, true, true)
        (full.volumeWentBelowHalf, full.visionWatchedTheMove, full.camerasLost, full.armedOnBattery) = (true, true, ["front", "rear"], true)
        return full
    }

    private func signed(_ event: Event) -> String { TestApp.text(EvidenceJSON.object(event.evidenceFacts).bytes) }

    /// Last, after a noise that persists, and in their order. Red: not one of them was signed.
    func testTheyAreSignedLastAndInOneOrder() {
        let facts = withEverything(record(kind: "armed")).evidenceFacts
        XCTAssertEqual(facts.suffix(8).map(\.key), ["persistentNoise"] + Self.names)
        let whole = signed(withEverything(record(kind: "armed")))
        XCTAssertTrue(whole.hasSuffix(
            #""coverCount":7,"persistentNoise":true,"soundHadNoReadings":true,"visionHadNoCamera":true,"armedByItself":true,"#
                + #""volumeWentBelowHalf":true,"visionWatchedTheMove":true,"camerasLost":["front","rear"],"armedOnBattery":true}"#), whole)
    }

    /// Each by itself brings one fact and changes no other. Red: it brought none, so a ZIP said less than the phone's own screen.
    func testEachBringsItsOwnFactAlone() {
        let changes: [(name: String, value: EvidenceJSON, set: (inout Event) -> Void)] = [
            ("soundHadNoReadings", .bool(true), { $0.soundHadNoReadings = true }), ("visionHadNoCamera", .bool(true), { $0.visionHadNoCamera = true }),
            ("armedByItself", .bool(true), { $0.armedByItself = true }), ("volumeWentBelowHalf", .bool(true), { $0.volumeWentBelowHalf = true }),
            ("visionWatchedTheMove", .bool(true), { $0.visionWatchedTheMove = true }),
            ("camerasLost", .array([.string("rear")]), { $0.camerasLost = ["rear"] }),
            ("armedOnBattery", .bool(true), { $0.armedOnBattery = true })
        ]
        XCTAssertEqual(changes.map(\.name), Self.names)
        for (name, value, set) in changes {
            let before = record([.motion]).evidenceFacts, after = record([.motion], set).evidenceFacts
            XCTAssertEqual(after.count, before.count + 1, name)
            XCTAssertEqual(Array(after.dropLast()), before, name)
            XCTAssertEqual(after.last, EvidenceJSON.Member(name, value))
        }
    }

    /// Each on the record that it belongs to, as the branch that sets it will: signed there, last, and saved with the log. A guard; the tests above
    /// have them on made-up records, where one left out on its own kind alone would not show.
    func testEachIsSignedAndSavedOnTheRecordItBelongsTo() throws {
        let belongs: [(name: String, record: Event)] = [
            ("soundHadNoReadings", record(kind: "armed") { $0.soundHadNoReadings = true }),
            ("visionHadNoCamera", record(kind: "armed") { $0.visionHadNoCamera = true }),
            ("armedByItself", record(kind: "armed") { $0.armedByItself = true }),
            ("volumeWentBelowHalf", record(kind: "volumeLow") { $0.volumeWentBelowHalf = true }),
            ("visionWatchedTheMove", record([.motion]) { $0.visionWatchedTheMove = true }),
            ("camerasLost", record([.touch]) { ($0.primaryCamera, $0.secondaryCamera, $0.camerasLost) = ("front", "rear", ["rear"]) }),
            ("armedOnBattery", record(kind: "armed") { $0.armedOnBattery = true })
        ]
        XCTAssertEqual(belongs.map(\.name), Self.names)
        for (name, event) in belongs {
            XCTAssertEqual(event.evidenceFacts.last?.key, name)
            XCTAssertTrue(signed(event).contains("\"\(name)\":"), "\(name): \(signed(event))")
            let read = try StoredJSON.decode(Event.self, from: JSONEncoder().encode(event))
            XCTAssertEqual(read, event, "\(name): saved and read again")
            XCTAssertEqual(read.evidenceFacts, event.evidenceFacts, "\(name): and signed the same")
        }
    }

    /// A record without them is signed byte for byte as 1.17 signed it, or the phone would sign its whole log again: the bytes are written out here.
    /// So is one whose fact is false, empty or a camera that there is none of, which says nothing. A guard; the table holds every
    /// other record's signed facts as 1.17 made them.
    func testARecordWithoutThemSignsAsBefore() {
        let head = #"{"startDate":1793000000000,"endDate":1793000000000,"triggeredSensors":"#
        let rest = #""interrupted":false,"interruptionCause":null,"sustainedCount":null,"wrongPINCount":null,"cancelCount":null,"#
            + #""ownerAttributed":false,"capturedOffline":false,"thermalState":null,"captureFailure":null,"captureFailuresByCamera":null,"#
            + #""primaryCamera":null,"primaryDuration":null,"secondaryCamera":null,"secondaryDuration":null,"mediaDiscarded":false}"#
        for change in [{ _ in }, {
            ($0.soundHadNoReadings, $0.visionHadNoCamera, $0.armedByItself) = (false, false, false)
            ($0.volumeWentBelowHalf, $0.visionWatchedTheMove, $0.camerasLost, $0.armedOnBattery) = (false, false, [], false)
        }, { $0.camerasLost = ["attic"] }] as [(inout Event) -> Void] {
            XCTAssertEqual(signed(record(kind: "armed", change)), head + #"[],"stateChange":"armed","# + rest)
            XCTAssertEqual(signed(record([.motion], change)), head + #"["motion"],"stateChange":null,"# + rest)
        }
        for row in TableRecords.fixedKinds + TableRecords.families + TableRecords.incidents + TableRecords.interruptions + TableRecords.moments {
            XCTAssertTrue(Set(row.event.evidenceFacts.map(\.key)).isDisjoint(with: Self.names), row.name)
        }
    }

    /// The cameras stand in one order, each once, whatever order they were lost in: another order would be another signature.
    /// Red: not signed.
    func testTheLostCamerasAreSignedInOneOrder() {
        for lost in [["front", "rear"], ["rear", "front"], ["rear", "front", "rear"]] {
            XCTAssertEqual(record([.touch]) { $0.camerasLost = lost }.evidenceFacts.last,
                           EvidenceJSON.Member("camerasLost", .array([.string("front"), .string("rear")])))
        }
    }

    /// They are saved with the log and read again, and a log saved without them has none (a guard).
    func testTheyAreSavedWithTheLogAndReadAgain() throws {
        let full = withEverything(record(kind: "armed"))
        XCTAssertEqual(try StoredJSON.decode(Event.self, from: JSONEncoder().encode(full)), full)
        let saved = try RecordTable.object(of: record(kind: "armed"))
        XCTAssertTrue(Set(saved.keys).isDisjoint(with: Self.names), "nothing is saved where nothing is set")
        let read = try StoredJSON.decode(Event.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertNil(read.soundHadNoReadings ?? read.visionHadNoCamera ?? read.armedByItself ?? read.volumeWentBelowHalf ?? read.visionWatchedTheMove)
        XCTAssertNil(read.camerasLost)
        XCTAssertNil(read.armedOnBattery)
    }

    /// None of them leaves this iPhone: not in an entry's record, nor in an event's, nor on the copy that another device reads (a guard).
    func testTheyStayOnThisIPhone() throws {
        for event in [withEverything(record(kind: "armed")), withEverything(record([.motion]))] {
            let json = event.metadataJSON.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            XCTAssertFalse(json.isEmpty, "a control")
            for name in Self.names { XCTAssertFalse(json.contains(name), name) }
            let copy = try XCTUnwrap(try RecordTable.copy(of: event, .today), "read by another device - a control")
            XCTAssertNil(copy.soundHadNoReadings ?? copy.visionHadNoCamera ?? copy.armedByItself ?? copy.volumeWentBelowHalf ?? copy.visionWatchedTheMove)
            XCTAssertNil(copy.camerasLost)
            XCTAssertNil(copy.armedOnBattery)
        }
    }

    /// The other six, likewise, each on the record it belongs to: once set in the log, an older copy written back, as the trip's own at its
    /// capture's end, does not take it away, or the record would be signed with it and then without. Red: the older copy's answer stood.
    func testAFactIsNotTakenBackByAnOlderCopy() {
        let facts: [(name: String, record: Event, field: WritableKeyPath<Event, Bool?>)] = [
            ("soundHadNoReadings", record(kind: "armed"), \.soundHadNoReadings), ("visionHadNoCamera", record(kind: "armed"), \.visionHadNoCamera),
            ("armedByItself", record(kind: "armed"), \.armedByItself), ("volumeWentBelowHalf", record(kind: "volumeLow"), \.volumeWentBelowHalf),
            ("visionWatchedTheMove", record([.motion]), \.visionWatchedTheMove), ("armedOnBattery", record(kind: "armed"), \.armedOnBattery)
        ]
        for (name, older, field) in facts {
            var newer = older
            newer[keyPath: field] = true
            XCTAssertEqual(EventStore.preservingMonotonicFields(current: newer, incoming: older)[keyPath: field], true, "\(name): an older copy")
            XCTAssertEqual(EventStore.preservingMonotonicFields(current: older, incoming: newer)[keyPath: field], true, "\(name): a newer one")
            XCTAssertNil(EventStore.preservingMonotonicFields(current: older, incoming: older)[keyPath: field], "\(name): never set - a control")
        }
    }

    /// A camera once lost stays lost: a copy of the event from before it, as the trip's own at its capture's end, does not bring it back, and
    /// one that lost the other camera adds it. Red: the older copy's answer stood.
    func testALostCameraIsNotTakenBackByAnOlderCopy() {
        func with(_ lost: [String]?) -> Event { record([.touch]) { $0.camerasLost = lost } }
        for (current, incoming, held) in [(["front"], nil, ["front"]), (["rear"], ["front"], ["front", "rear"]), (["front", "rear"], ["rear"], ["front", "rear"]),
                                          (nil, ["rear"], ["rear"])] as [([String]?, [String]?, [String]?)] {
            XCTAssertEqual(EventStore.preservingMonotonicFields(current: with(current), incoming: with(incoming)).camerasLost, held)
        }
        XCTAssertNil(EventStore.preservingMonotonicFields(current: with(nil), incoming: with(nil)).camerasLost, "none lost - a control")
    }
}
