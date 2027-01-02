//
//  Item290RecordRulesTests.swift
//  MalinoisTests
//
//  What Malinois does with a record because of what it is (`RecordRules`, ADR 0132): one row for each sort of record, with every question that it
//  answers with yes. It is Appendix A of docs/design/1.17/event-log.md as the code has it. What each kind of entry, each mix and each missing
//  field answers is in the kept table (Item290RecordTableTests), which asks the places that ask these.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290RecordRulesTests: XCTestCase {
    private static let questions: [(name: String, answer: (Event) -> Bool)] = [
        ("an entry", RecordRules.isAnEntry),
        ("of a flood", RecordRules.isOfAFlood),
        ("a flood's record", RecordRules.isAFloodsRecord),
        ("goes up as a status entry", RecordRules.goesUpAsAStatusEntry),
        ("told as it is sent", RecordRules.isToldAsItIsSent),
        ("new until read", RecordRules.isNewUntilRead),
        ("among the first incidents", RecordRules.isAmongTheFirstIncidents),
        ("placed by its time", RecordRules.isPlacedByItsTime),
        ("ends monitoring", { RecordRules.endsMonitoring($0, identified: true) }),
        ("only while disarmed", RecordRules.isWrittenOnlyWhileDisarmed),
        ("no calm disarm", RecordRules.speaksAgainstACalmDisarm),
        ("red", RecordRules.isRed),
        ("shown whole", RecordRules.isShownWhole),
        ("duration", RecordRules.showsDuration),
        ("recording", RecordRules.showsRecording),
        ("a sentence already", RecordRules.isASentenceAlready)
    ]

    private static let at = Date(timeIntervalSince1970: 1_798_000_000)

    /// A trip of two seconds, changed.
    private func record(_ change: (inout Event) -> Void = { _ in }) -> Event {
        var event = Event(startDate: Self.at, endDate: Self.at.addingTimeInterval(2), triggeredSensors: [.touch])
        change(&event)
        return event
    }

    /// An entry of `kind`, or an interruption, of one moment.
    private func entry(_ kind: String?, _ change: (inout Event) -> Void = { _ in }) -> Event {
        var event = Event(startDate: Self.at, endDate: Self.at, triggeredSensors: [], stateChange: kind)
        change(&event)
        return event
    }

    private func check(_ name: String, _ record: Event, watch: WatchAlertMessage.Kind?, _ yes: Set<String>,
                       file: StaticString = #filePath, line: UInt = #line) {
        let known = Set(Self.questions.map(\.name))
        XCTAssertEqual(yes.subtracting(known), [], "\(name): a question that nobody asks", file: file, line: line)
        let answered = Set(Self.questions.filter { $0.answer(record) }.map(\.name))
        XCTAssertEqual(answered.subtracting(yes).sorted(), [], "\(name): yes, and should be no", file: file, line: line)
        XCTAssertEqual(yes.subtracting(answered).sorted(), [], "\(name): no, and should be yes", file: file, line: line)
        XCTAssertEqual(RecordRules.alertOnTheWatch(record), watch, "\(name): the Watch's alert", file: file, line: line)
    }

    func testAnEventsAnswers() {
        let trip: Set = ["new until read", "among the first incidents", "no calm disarm", "duration"]
        check("a trip", record(), watch: .tamper, trip)
        check("marked by the right PIN", record { $0.ownerAttributed = true }, watch: .tamper, trip.subtracting(["no calm disarm"]))
        check("a wrong PIN", record { $0.triggeredSensors = []; $0.wrongPINCount = 2 }, watch: .tamper,
              trip.union(["shown whole", "a sentence already"]))
        check("a flood's record", record { $0.sustainedCount = 5 }, watch: .tamper, trip.union(["of a flood", "a flood's record"]))
        check("a photo of a flood", record { $0.sustainedCount = 1 }, watch: .tamper, trip.union(["of a flood"]))
        check("a trip with a clip", record { $0.primaryCamera = "rear"; $0.primaryDuration = 8 }, watch: .tamper,
              trip.subtracting(["duration"]).union(["recording"]))
        check("a flood with a clip", record { $0.primaryCamera = "rear"; $0.primaryDuration = 8; $0.sustainedCount = 5 }, watch: .tamper,
              trip.union(["recording", "of a flood", "a flood's record"]))
        check("a signal loss", record { $0.triggeredSensors = [] }, watch: .tamper, trip.subtracting(["duration"]))
        check("a noise that persists", record { $0.triggeredSensors = [.audio]; $0.persistentNoise = true }, watch: .tamper,
              ["new until read", "no calm disarm"])
        check("another device's trip", record { $0.sourceDevice = "iPad" }, watch: nil,
              trip.subtracting(["no calm disarm"]).union(["placed by its time"]))
    }

    /// An interruption is evidence for its upload, for what is new, for the Watch and for a calm disarm, and an entry for the limits and a ZIP.
    func testAnInterruptionsAnswers() {
        let interruption: Set = ["an entry", "told as it is sent", "new until read", "ends monitoring", "no calm disarm", "a sentence already"]
        check("an interruption", entry(nil) { $0.interrupted = true }, watch: .tamper, interruption)
        let stop = entry(nil) {
            $0.interrupted = true
            $0.interruptionCause = InterruptionCause.rebooted.rawValue
            $0.endDate = Self.at.addingTimeInterval(600)
        }
        check("a stop with its times", stop, watch: .tamper, interruption.union(["placed by its time", "shown whole"]))
        let left = entry(nil) {
            $0.interrupted = true
            $0.interruptionCause = InterruptionCause.backgroundedDuringCountdown.rawValue
        }
        check("left before arming", left, watch: .tamper, interruption.union(["only while disarmed", "shown whole"]))
        // Malinois gives an interruption no clip; a damaged log's could name one, and its screen shows no length then.
        check("one with a clip's length", entry(nil) { ($0.interrupted, $0.primaryCamera, $0.primaryDuration) = (true, "rear", 8) }, watch: .tamper, interruption)
    }

    func testAStatusEntrysAnswers() {
        let status: Set = ["an entry", "goes up as a status entry"]
        check("armed", entry("armed"), watch: nil, status)
        check("disarmed", entry("disarmed"), watch: .disarm, status.union(["ends monitoring"]))
        check("a cancelled countdown", entry("armingCancelled"), watch: .disarm, status.union(["ends monitoring", "only while disarmed"]))
        check("a re-arm left out", entry("reArmSkipped"), watch: nil, status.union(["ends monitoring", "only while disarmed"]))
        check("reinstalled", entry("reinstalled"), watch: nil, status.union(["ends monitoring", "only while disarmed", "shown whole"]))
        XCTAssertFalse(RecordRules.endsMonitoring(entry("reinstalled"), identified: false), "it can be another phone's of the same name")
        check("a line of the evidence signer's", entry("signaturesMissing"), watch: nil,
              status.union(["red", "shown whole", "placed by its time"]))
        check("a new signing key", entry("newSigningKey"), watch: nil, status.union(["new until read", "shown whole", "placed by its time"]))
        check("events never saved", entry("eventsNotSaved"), watch: nil, status.union(["new until read", "shown whole"]))
        check("a kind that no version writes", entry("notAKind"), watch: nil, status)
    }

    /// Malinois writes no entry that is an interruption too; a damaged log or another device's record could have it. It goes up as a status entry and
    /// alerts nobody, and ends monitoring as an interruption does.
    func testAnEntryThatIsAnInterruptionToo() {
        check("both", entry("armed") { $0.interrupted = true }, watch: nil,
              ["an entry", "goes up as a status entry", "ends monitoring", "a sentence already"])
    }
}
