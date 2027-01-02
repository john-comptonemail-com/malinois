//
//  Item290StoredEntryTests.swift
//  MalinoisTests
//
//  What a saved record of the event log depends on, spelled out. A record that a build can't read sets the whole log aside, and then everybody's at once: a
//  part that every record must have, and that older ones lack, a value taken out of one of the two closed lists, or a type changed. And the reader of a
//  damaged log rests on it that no record has a list of objects (`SetAsideLog.nextRecord`). Whoever changes one of these comes past this page. Guards all:
//  they hold as they were written.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290StoredEntryTests: XCTestCase {
    /// The parts that every record must have. An older record without one more could not be read.
    private static let required: Set<String> = ["id", "startDate", "endDate", "triggeredSensors", "motionTrace", "audioTrace", "cloudSyncState"]

    /// Every part, with its type. A new one is a value that may be missing, and no list of objects.
    private static let parts: [String: String] = [
        "id": "UUID", "startDate": "Date", "endDate": "Date", "triggeredSensors": "Array<SensorType>", "motionTrace": "Array<Double>",
        "audioTrace": "Array<Double>", "cloudSyncState": "CloudSyncState",
        "mediaFilename": "Optional<String>", "secondaryMediaFilename": "Optional<String>", "thumbnailData": "Optional<Data>",
        "primaryCamera": "Optional<String>", "primaryDuration": "Optional<Double>", "secondaryCamera": "Optional<String>",
        "secondaryDuration": "Optional<Double>", "visionTrace": "Optional<Array<Double>>", "capturedOffline": "Optional<Bool>",
        "sustainedCount": "Optional<Int>", "ownerAttributed": "Optional<Bool>", "interrupted": "Optional<Bool>",
        "interruptionCause": "Optional<String>", "stateChange": "Optional<String>", "sourceDevice": "Optional<String>",
        "sourceDeviceIdentifier": "Optional<StoredDeviceIdentifier>", "cloudRevision": "Optional<Int>", "mediaDiscarded": "Optional<Bool>",
        "mediaDiscardUnchecked": "Optional<Bool>", "uploadedMedia": "Optional<Array<String>>", "receiptEpoch": "Optional<Int>",
        "keptLocal": "Optional<Bool>", "filesStayOnThisPhone": "Optional<Bool>", "backupUndecided": "Optional<Bool>",
        "armedSession": "Optional<String>", "visionReferenceFilename": "Optional<String>", "visionReferenceTakenAt": "Optional<Date>",
        "motionJoltBarMicroG": "Optional<Int>", "motionSensitivity": "Optional<String>", "motionReadings": "Optional<Int>",
        "thumbnailCameraUnknown": "Optional<Bool>", "captureFailure": "Optional<String>",
        "captureFailuresByCamera": "Optional<Dictionary<String, String>>", "cloudMediaManifest": "Optional<Array<String>>",
        "wrongPINCount": "Optional<Int>", "cancelCount": "Optional<Int>", "coverCount": "Optional<Int>", "persistentNoise": "Optional<Bool>",
        "soundHadNoReadings": "Optional<Bool>", "soundWasNotAllowed": "Optional<Bool>", "motionWasNotAllowed": "Optional<Bool>", "armedOnBattery": "Optional<Bool>",
        "visionHadNoCamera": "Optional<Bool>", "armedByItself": "Optional<Bool>",
        "volumeWentBelowHalf": "Optional<Bool>", "visionWatchedTheMove": "Optional<Bool>", "camerasLost": "Optional<Array<String>>",
        "thermalState": "Optional<String>"
    ]

    /// The parts of a record and their types are the ones written down here.
    func testTheRecordsParts() {
        let found = Dictionary(uniqueKeysWithValues: Mirror(reflecting: record()).children.compactMap { child in
            child.label.map { ($0, String(describing: type(of: child.value))) }
        })
        for name in Set(found.keys).union(Self.parts.keys).sorted() { XCTAssertEqual(found[name], Self.parts[name], name) }
    }

    /// No record has a list of objects: `,{"` stands between two records alone, by which the reader of a damaged log finds the next one.
    func testNoRecordHasAListOfObjects() {
        for (name, type) in Self.parts where type.contains("Array<") {
            XCTAssertTrue(["SensorType", "Double", "String"].contains { type.contains("Array<\($0)>") }, "\(name): \(type)")
        }
    }

    /// Without one of the seven a record can't be read; a record of the seven alone, as a first version could have written it, can.
    func testTheSevenPartsThatMustBeThere() throws {
        let whole = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record())) as? [String: Any])
        XCTAssertEqual(Set(whole.keys), Self.required, "a record with nothing else set saves the seven")
        func isRead(_ parts: [String: Any]) throws -> Bool {
            (try? StoredJSON.decode(Event.self, from: JSONSerialization.data(withJSONObject: parts))) != nil
        }
        XCTAssertTrue(try isRead(whole))
        for name in Self.required { XCTAssertFalse(try isRead(whole.filter { $0.key != name }), "\(name) must be there") }
    }

    /// The two closed lists in a record. A value taken out, or written another way, makes every record that has it unreadable; a value more makes it so for an older build,
    /// and doesn't compile here.
    func testTheTwoClosedLists() throws {
        func written(_ state: CloudSyncState) -> String {
            switch state {
            case .pending: "pending"
            case .synced: "synced"
            case .localOnly: "localOnly"
            }
        }
        func written(_ sensor: SensorType) -> String {
            switch sensor {
            case .motion: "motion"
            case .power: "power"
            case .proximity: "proximity"
            case .audio: "audio"
            case .vision: "vision"
            case .camera: "camera"
            case .touch: "touch"
            }
        }
        for state in [CloudSyncState.pending, .synced, .localOnly] { XCTAssertEqual(state.rawValue, written(state)) }
        XCTAssertEqual(SensorType.allCases.count, 7)
        for sensor in SensorType.allCases { XCTAssertEqual(sensor.rawValue, written(sensor)) }
    }

    private func record() -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion])
    }
}
