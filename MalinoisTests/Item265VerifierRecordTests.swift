//
//  Item265VerifierRecordTests.swift
//  MalinoisTests
//
//  The Mac verifier prints the shared record as a revision signed it (ADR 0115): its times, what tripped or what kind of
//  entry it is, a wrong PIN's count, the "Right PIN entered" mark and every other fact it sets, a fact it lacks as "not in the
//  record" and one it cannot read as "unreadable", every name and value quoted; its first line says the name is not
//  signed, the KEYS line says "an App Store build", and the words under PASS say what the ZIP shows in full. macOS only,
//  as the verifier's other tests; on the simulator this file is empty.
//

#if os(macOS)
import Foundation
import XCTest
@testable import Malinois

final class Item265VerifierRecordTests: XCTestCase {

    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("Item265Verifier-\(UUID().uuidString)")
    private let shared = UUID(uuidString: "6F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9") ?? UUID()
    private let other = UUID(uuidString: "00000000-0000-4000-8000-0000000000B2") ?? UUID()
    private let photo = Data("a photo's bytes".utf8)
    /// The mark's name has changed, and an older iPhone still shows the old one: the block's line has both.
    private static let markName = "  Right PIN entered mark, called You (disarm) before 1.18: "
    private static let markYes = markName + "yes (recorded while the phone was being disarmed)\n"

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: base)
        super.tearDown()
    }

    // MARK: - The record's block

    /// A pass: the block, named as the revision the export names, with every line; the motion facts of a sampled arm
    /// among the other facts.
    func testThePassPrintsTheRecordAsTheExportedRevisionSignedIt() throws {
        let facts = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_003_000)),
                     member("triggeredSensors", .array([.string("touch")])), member("stateChange", .null),
                     member("interrupted", .bool(false)), member("interruptionCause", .null),
                     member("sustainedCount", .null), member("wrongPINCount", .int(2)), member("cancelCount", .null),
                     member("ownerAttributed", .bool(true)), member("capturedOffline", .bool(true)),
                     member("primaryCamera", .string("front")), member("mediaDiscarded", .bool(false)),
                     member("motionJoltBarMicroG", .int(94243)), member("motionSensitivity", .string("medium"))]
        let outcome = try check(facts: facts)
        XCTAssertEqual(outcome.status, 3, outcome.text)   // the tests' own root, not Apple's (ADR 0119)
        XCTAssertTrue(outcome.text.contains("The record shared: \(shared.uuidString)\n\nTHE RECORD, as revision 1 signed it "
                                            + "(the revision the export names; times are the phone's, shown in this Mac's zone)\n"),
                      outcome.text)
        XCTAssertTrue(outcome.text.contains("  began \(time(1_793_000_000_000)), ended \(time(1_793_000_003_000))\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  tripwires: touch\n  wrong PINs entered: 2\n" + Self.markYes), outcome.text)
        XCTAssertTrue(outcome.text.contains("  other facts: capturedOffline yes; primaryCamera front; motionJoltBarMicroG 94243; "
                                            + "motionSensitivity medium\n"), outcome.text)
    }

    /// The ZIP of an arm on battery passes, and the check prints that among the arm's other facts. One made before 1.18 passes as it did: the same lines, word for word, and
    /// nothing of a fact that it doesn't have (a guard, as for the pass: neither needs a line of the check's own).
    func testAnArmOnBatteryPassesAndAnOlderZIPSaysWhatItSaid() throws {
        let of1Point17 = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_000_000)), member("triggeredSensors", .array([])),
                          member("stateChange", .string("armed")), member("ownerAttributed", .bool(false)), member("motionJoltBarMicroG", .int(94243)),
                          member("motionSensitivity", .string("medium"))]
        func block(_ facts: [EvidenceJSON.Member]) throws -> String {
            let outcome = try check(facts: facts)
            XCTAssertEqual(outcome.status, 3, outcome.text)   // a pass by the tests' own root (ADR 0119)
            return try XCTUnwrap(outcome.text.components(separatedBy: "\nTHE RECORD, ").last?.components(separatedBy: "\n\nKEYS\n").first)
        }
        let older = try block(of1Point17)
        XCTAssertTrue(older.hasSuffix("\n  other facts: motionJoltBarMicroG 94243; motionSensitivity medium"), older)
        XCTAssertEqual(try block(of1Point17 + [member("armedOnBattery", .bool(true))]), older + "; armedOnBattery yes")
        // One of 1.18 without it, with others of its new facts, says those and nothing of a battery.
        let others = [member("soundHadNoReadings", .bool(true)), member("armedByItself", .bool(true))]
        XCTAssertEqual(try block(of1Point17 + others), older + "; soundHadNoReadings yes; armedByItself yes")
    }

    /// A problem report names the last revision this ZIP shows.
    func testAProblemReportNamesTheLastRevisionShown() throws {
        let phone = try TestPhone()
        try phone.certifyKey()
        try phone.sign(revision(1, facts: [member("startDate", .int(1_793_000_000_000))]), shown: true)
        try phone.sign(revision(2, facts: [member("startDate", .int(1_793_000_000_000)), member("ownerAttributed", .bool(true))]),
                       shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)   // no export
        XCTAssertTrue(outcome.text.contains("\nTHE RECORD, as revision 2 signed it (the last this ZIP shows; "), outcome.text)
        XCTAssertTrue(outcome.text.contains(Self.markYes), outcome.text)
    }

    /// The label, by comparison: the export's only on a pass whose number is the export's revision.
    func testTheLabelIsChosenByComparison() {
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 3, exported: 3), "the revision the export names")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 10_000, exported: 10_001), "the last this ZIP shows")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: false, shown: 3, exported: 3), "the last this ZIP shows")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 3, exported: nil), "the last this ZIP shows")
    }

    /// No revision of the record the verifier can read: its line, and no block.
    func testNoRevisionItCanReadIsSaidSo() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(.record(EvidenceForm.Record(id: other, revision: 1, signedAt: 1_793_000_000_001, app: "1.15 (93)",
                                                   facts: [member("startDate", .int(1_793_000_000_001))], attachments: [])),
                       shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertTrue(outcome.text.contains("\nTHE RECORD: no signed revision of it could be read\n"), outcome.text)
        XCTAssertFalse(outcome.text.contains("THE RECORD, as revision"), outcome.text)
    }

    /// A fact the revision lacks, absent or null, is "not in the record", and one of another type "unreadable", on every
    /// line of the block; an empty tripwire list is none.
    func testAFactLackedOrUnreadableIsSaidSoOnEveryLine() throws {
        var outcome = try check(facts: [member("endDate", .null), member("triggeredSensors", .array([])),
                                        member("ownerAttributed", .string("yes"))])
        XCTAssertTrue(outcome.text.contains("  began not in the record, ended not in the record\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  tripwires: none\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains(Self.markName + "unreadable\n"), outcome.text)
        outcome = try check(facts: [member("startDate", .string("noon")), member("endDate", .int(1_793_000_000_000)),
                                    member("stateChange", .string("armed"))])
        XCTAssertTrue(outcome.text.contains("  began unreadable, ended \(time(1_793_000_000_000))\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  status entry: armed\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains(Self.markName + "not in the record\n"), outcome.text)
        outcome = try check(facts: [member("interrupted", .bool(true)), member("interruptionCause", .null), member("ownerAttributed", .bool(false))])
        XCTAssertTrue(outcome.text.contains("  interruption, with no cause in the record\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains(Self.markName + "no\n"), outcome.text)
    }

    /// A record is an event with its tripwires, a status entry or an interruption, and the app signs what makes it one alone: its
    /// line reads as it did. One that carries another's too has all of it said, whatever it is, on the same line.
    func testARecordWithMoreThanOneKindHasEachSaid() throws {
        func line(_ kind: EvidenceJSON, _ tripwires: EvidenceJSON, _ interrupted: EvidenceJSON = .bool(false), _ cause: EvidenceJSON = .null) throws -> String {
            let outcome = try check(facts: [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_000_000)),
                                            member("triggeredSensors", tripwires), member("stateChange", kind),
                                            member("interrupted", interrupted), member("interruptionCause", cause)])
            XCTAssertEqual(outcome.status, 3, outcome.text)
            XCTAssertTrue(outcome.text.contains("\n  other facts: none\n"), outcome.text)
            let block = try XCTUnwrap(outcome.text.components(separatedBy: "\nTHE RECORD, as revision ").last)
            // A report without a record has no third line. That fails this test, and doesn't end the run for the tests after it.
            let lines = block.components(separatedBy: "\n")
            return try XCTUnwrap(lines.count > 2 ? lines[2] : nil, outcome.text)
        }
        let armed = EvidenceJSON.string("armed"), none = EvidenceJSON.array([]), motion = EvidenceJSON.array([.string("motion")])
        // As the app signs each of the three.
        XCTAssertEqual(try line(.null, motion), "  tripwires: motion")
        XCTAssertEqual(try line(.null, none), "  tripwires: none", "a signal loss's")
        XCTAssertEqual(try line(armed, none), "  status entry: armed")
        XCTAssertEqual(try line(.null, none, .bool(true), .string("locked")), "  interruption: locked")
        XCTAssertEqual(try line(.null, none, .bool(true)), "  interruption, with no cause in the record", "the phone couldn't tell")
        // As it never does.
        XCTAssertEqual(try line(armed, motion), "  status entry: armed; tripwires: motion")
        XCTAssertEqual(try line(armed, .array([.string("motion\nPASS"), .string("touch")])), "  status entry: armed; tripwires: motion\\u{A}PASS, touch")
        XCTAssertEqual(try line(armed, .bool(false)), "  status entry: armed; tripwires: unreadable")
        XCTAssertEqual(try line(.null, none, .bool(true), .int(3)), "  interruption: unreadable")
        XCTAssertEqual(try line(.null, motion, .bool(true), .string("locked")), "  interruption: locked; tripwires: motion")
        XCTAssertEqual(try line(armed, motion, .bool(true), .string("locked")), "  status entry: armed; interruption: locked; tripwires: motion")
        XCTAssertEqual(try line(armed, none, .bool(false), .string("locked")), "  status entry: armed; interruption's cause: locked")
        XCTAssertEqual(try line(.null, motion, .int(1), .string("locked")), "  tripwires: motion; interruption: unreadable; interruption's cause: locked")
    }

    /// Beside the shared record the phone shows its session's status entries and interruptions, and SIGNATURES names each for what
    /// it is, so that a reader learns that the monitoring was interrupted. A record that is neither stays "a record".
    func testAnInterruptionBesideTheSharedRecordIsNamedAsOne() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        let beside: [[EvidenceJSON.Member]] = [
            [member("stateChange", .string("armed")), member("interrupted", .bool(false))],
            [member("stateChange", .null), member("interrupted", .bool(true)), member("interruptionCause", .null)],
            [member("stateChange", .null), member("interrupted", .bool(false)), member("triggeredSensors", .array([.string("motion")]))],
        ]
        for facts in beside {
            try phone.sign(.record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_001, app: "1.18 (99)", facts: facts, attachments: [])),
                           shown: true)
        }
        try phone.sign(revision(1, facts: [member("interrupted", .bool(true))]), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...4])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        for (offset, name) in ["status armed", "interruption", "a record", "THE RECORD SHARED"].enumerated() {
            XCTAssertTrue(outcome.text.contains("\n  counter \(offset + 1): \(name), revision 1, signed "), outcome.text)
        }
    }

    /// Names and values, at the top level and nested, each with a line break, are quoted: none starts a line of its own.
    func testNamesAndValuesAreQuoted() throws {
        let outcome = try check(facts: [member("start\nDate", .int(1)), member("primaryCamera", .string("front\nPASS")),
                                        member("captureFailuresByCamera", .object([member("re\nar", .string("a\nb"))]))])
        XCTAssertFalse(outcome.text.contains("\nPASS\nb"), outcome.text)
        XCTAssertTrue(outcome.text.contains("start\\u{A}Date 1"), outcome.text)
        XCTAssertTrue(outcome.text.contains("primaryCamera front\\u{A}PASS"), outcome.text)
        XCTAssertTrue(outcome.text.contains("re\\u{A}ar: a\\u{A}b"), outcome.text)
    }

    // MARK: - What an earlier signed revision said (ADR 0131)

    /// The lines under the last revision's facts for a record signed first with `earlier` and at last with `last`.
    private func lines(_ earlier: [[EvidenceJSON.Member]], last: [EvidenceJSON.Member]) throws -> [String] {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        for (offset, facts) in (earlier + [last]).enumerated() { try phone.sign(revision(Int64(offset + 1), facts: facts), shown: true) }
        let count = UInt32(earlier.count + 1)
        try phone.sign(export(Int64(count), shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...count])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, "information, never a problem: \(outcome.text)")
        let block = try XCTUnwrap(outcome.text.components(separatedBy: "\n  other facts: ").last?.components(separatedBy: "\n\nKEYS\n").first)
        return Array(block.components(separatedBy: "\n").dropFirst())
    }

    private static let askTheSender = "  Ask the sender about each of these changes. A corrected clock on the iPhone can move the end back."

    /// A fact the first revision signed and the last has otherwise is said, with what the first said and its number: a
    /// tripwire taken away, another start, an earlier end, a mark or a count taken back, and what kind of entry it is,
    /// which never changes, even where the first had none. The approved words follow.
    func testWhatAnEarlierRevisionSaidOtherwiseIsSaid() throws {
        let first = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_009_000)),
                     member("triggeredSensors", .array([.string("motion"), .string("touch")])), member("stateChange", .null),
                     member("wrongPINCount", .int(2)), member("ownerAttributed", .bool(true)), member("primaryCamera", .string("front"))]
        XCTAssertEqual(try lines([first], last: first), [], "the same facts signed again say nothing")
        let last = [member("startDate", .int(1_793_000_001_000)), member("endDate", .int(1_793_000_002_000)),
                    member("triggeredSensors", .array([.string("touch")])), member("stateChange", .string("armed")),
                    member("wrongPINCount", .null), member("ownerAttributed", .bool(false)), member("primaryCamera", .string("front"))]
        XCTAssertEqual(try lines([first], last: last), [
            "  an earlier signed revision said otherwise: began (revision 1: “\(time(1_793_000_000_000))”), ended (revision 1: "
                + "“\(time(1_793_000_009_000))”), tripwires (revision 1: “motion, touch”), status entry (revision 1: “not in the record”), "
                + "wrong PINs entered (revision 1: “2”), Right PIN entered mark (revision 1: “yes”)",
            Self.askTheSender,
        ])
    }

    /// What the app sets as it makes a record can't be added later: whether the phone was offline, its heat, Motion's setting
    /// at the arming, the time of the picture Vision compared against. A revision that has one the first did not is said
    /// otherwise, though nothing was there before.
    func testAFactSetAsTheRecordIsMadeIsNoAddition() throws {
        for (fact, value) in [("capturedOffline", EvidenceJSON.bool(true)), ("thermalState", .string("critical")), ("motionSensitivity", .string("low")),
                              ("motionJoltBarMicroG", .int(1)), ("motionReadings", .int(1)), ("persistentNoise", .bool(true))] {
            let shown = value == .bool(true) ? "no" : "not in the record"
            XCTAssertEqual(try lines([[member(fact, value == .bool(true) ? .bool(false) : .null)]], last: [member(fact, value)]), [
                "  an earlier signed revision said otherwise: \(fact) (revision 1: “\(shown)”)", Self.askTheSender,
            ], fact)
        }
    }

    /// What Malinois itself never does is said otherwise, though it adds or lowers no more than a number, a tripwire or a note:
    /// an event becomes no run of activity, an entry without a tripwire gets none, the short covered screens are taken back one
    /// at a time, and why a photo is missing stays, for the whole and for each camera. Each is seen where a later revision hides
    /// it again.
    func testWhatMalinoisNeverDoesIsNoAddition() throws {
        func otherwise(_ words: String) -> [String] { ["  an earlier signed revision said otherwise: " + words, Self.askTheSender] }
        XCTAssertEqual(try lines([[member("sustainedCount", .null)]], last: [member("sustainedCount", .int(1))]),
                       otherwise("sustainedCount (revision 1: “not in the record”)"))
        for kind in [member("stateChange", .string("armed")), member("interrupted", .bool(true)), member("stateChange", .null)] {
            XCTAssertEqual(try lines([[kind, member("triggeredSensors", .array([]))]], last: [kind, member("triggeredSensors", .array([.string("motion")]))]),
                           otherwise("tripwires (revision 1: “none”)"), kind.key)
        }
        let covers = [5, 1, 6].map { [member("stateChange", .string("coversCapped")), member("coverCount", .int($0))] }
        XCTAssertEqual(try lines(Array(covers.dropLast()), last: covers[2]), otherwise("coverCount (revision 1: “5”; revision 2: “1”)"))
        func note(_ reason: String?) -> [EvidenceJSON.Member] { [member("captureFailure", reason.map(EvidenceJSON.string) ?? .null)] }
        XCTAssertEqual(try lines([note("cameraBusy")], last: note(nil)), otherwise("captureFailure (revision 1: “cameraBusy”)"))
        func reasons(_ cameras: [String]) -> [EvidenceJSON.Member] {
            [member("captureFailuresByCamera", cameras.isEmpty ? .null : .object(cameras.map { member($0, .string("captureTimedOut")) }))]
        }
        XCTAssertEqual(try lines([reasons(["front", "rear"])], last: reasons(["front"])),
                       otherwise("captureFailuresByCamera (revision 1: “{front: captureTimedOut, rear: captureTimedOut}”)"))
        for fact in ["soundHadNoReadings", "visionHadNoCamera", "armedByItself", "armedOnBattery"] {
            XCTAssertEqual(try lines([[member("stateChange", .string("armed"))]], last: [member("stateChange", .string("armed")), member(fact, .bool(true))]),
                           otherwise("\(fact) (revision 1: “not in the record”)"), "known as the entry is made")
        }
        func lost(_ cameras: String...) -> [EvidenceJSON.Member] { [member("camerasLost", .array(cameras.map(EvidenceJSON.string)))] }
        XCTAssertEqual(try lines([lost("front", "rear")], last: lost("front")), otherwise("camerasLost (revision 1: “[front, rear]”)"))
        XCTAssertEqual(try lines([reasons(["rear"]), reasons([])], last: reasons(["rear"])),
                       otherwise("captureFailuresByCamera (revision 1: “{rear: captureTimedOut}”; revision 2: “not in the record”)"))
    }

    /// What a revision adds while an event goes on is a line of its own, which accuses nobody: a tripwire more, a later end, a
    /// higher count, the mark, a photo that comes when the first shot failed and leaves the note on why, a camera's own note, a
    /// movement that Vision watched as it joined an event, a photo or clip that went since, and the count of short covered screens,
    /// which Malinois raises, and lowers by one, itself.
    func testWhatWasAddedSinceIsSaidApart() throws {
        let first = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_000_000)),
                     member("triggeredSensors", .array([.string("motion")])), member("wrongPINCount", .int(1)),
                     member("ownerAttributed", .bool(false)), member("captureFailure", .string("cameraBusy"))]
        let last = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_004_000)),
                    member("triggeredSensors", .array([.string("motion"), .string("touch")])), member("wrongPINCount", .int(3)),
                    member("ownerAttributed", .bool(true)), member("captureFailure", .string("cameraBusy")),
                    member("captureFailuresByCamera", .object([member("front", .string("captureTimedOut"))])), member("primaryCamera", .string("front"))]
        XCTAssertEqual(try lines([first], last: last), [
            "  added or updated since an earlier signed revision: ended (revision 1: “\(time(1_793_000_000_000))”), tripwires (revision 1: "
                + "“motion”), wrong PINs entered (revision 1: “1”), Right PIN entered mark (revision 1: “no”), captureFailuresByCamera (revision 1: "
                + "“not in the record”), primaryCamera (revision 1: “not in the record”)",
        ])
        let run = [1, 2, 40].map { [member("triggeredSensors", .array([.string("audio")])), member("sustainedCount", .int($0))] }
        XCTAssertEqual(try lines(Array(run.dropLast()), last: run[2]),
                       ["  added or updated since an earlier signed revision: sustainedCount (revision 1: “1”)"], "a run of activity")
        let touched = [member("triggeredSensors", .array([.string("touch")]))]
        let moved = [member("triggeredSensors", .array([.string("motion"), .string("touch")])), member("visionWatchedTheMove", .bool(true))]
        func lost(_ cameras: String...) -> [EvidenceJSON.Member] { [member("camerasLost", .array(cameras.map(EvidenceJSON.string)))] }
        XCTAssertEqual(try lines([touched, moved, moved + lost("rear")], last: moved + lost("front", "rear")),
                       ["  added or updated since an earlier signed revision: tripwires (revision 1: “touch”), visionWatchedTheMove (revision 1: "
                           + "“not in the record”), camerasLost (revision 1: “not in the record”)"], "a movement that joined, and then both files gone")
        func counts(_ values: [EvidenceJSON]) -> [[EvidenceJSON.Member]] {
            values.map { [member("stateChange", .string("coversCapped")), member("coverCount", $0)] }
        }
        let covers = counts([.null, .int(1), .int(2), .int(1)])
        XCTAssertEqual(try lines(Array(covers.dropLast()), last: covers[3]), [
            "  added or updated since an earlier signed revision: coverCount (revision 1: “not in the record”)",
        ], "raised, and taken back")
    }

    /// Each revision is compared with the next, not with the last alone: what was taken back in between is said, with both
    /// revisions, though the last has it again or has more; and a sender's text in one is shown, never acted on.
    func testEachRevisionIsComparedWithTheNext() throws {
        func facts(_ tripwires: [String], _ note: String?) -> [EvidenceJSON.Member] {
            [member("triggeredSensors", .array(tripwires.map(EvidenceJSON.string))), member("note", note.map(EvidenceJSON.string) ?? .null)]
        }
        func otherwise(_ words: String) -> [String] { ["  an earlier signed revision said otherwise: " + words, Self.askTheSender] }
        XCTAssertEqual(try lines([facts(["touch"], nil), facts(["touch", "vision"], "a\nPASS")], last: facts(["touch"], nil)),
                       otherwise("tripwires (revision 2: “touch, vision”), note (revision 2: “a\\u{A}PASS”)"))
        XCTAssertEqual(try lines([facts(["touch"], nil), facts(["touch", "motion"], nil)], last: facts(["touch", "vision"], nil)),
                       otherwise("tripwires (revision 2: “touch, motion”)"), "what was only added to since the first doesn't hide it")
        XCTAssertEqual(try lines([facts(["touch"], "b"), facts(["touch", "vision"], "c")], last: facts(["touch", "vision"], "d")),
                       otherwise("note (revision 1: “b”; revision 2: “c”)")
                           + ["  added or updated since an earlier signed revision: tripwires (revision 1: “touch”)"])
        let wrongPINs = [2, 1, 3].map { [member("wrongPINCount", .int($0))] }
        XCTAssertEqual(try lines(Array(wrongPINs.dropLast()), last: wrongPINs[2]),
                       otherwise("wrong PINs entered (revision 1: “2”; revision 2: “1”)"), "it fell, though it rose again")
        XCTAssertEqual(try lines([facts(["motion"], nil), facts([], nil)], last: facts(["motion"], nil)),
                       otherwise("tripwires (revision 1: “motion”; revision 2: “none”)"), "gone, and back again")
        let rising = [1, 2, 3].map { [member("wrongPINCount", .int($0))] }
        XCTAssertEqual(try lines(Array(rising.dropLast()), last: rising[2]),
                       ["  added or updated since an earlier signed revision: wrong PINs entered (revision 1: “1”)"])
    }

    /// Two times that would read the same to the second are shown to the millisecond, both of them, so that the reader can
    /// see what differs.
    func testTimesThatDifferWithinASecondAreShownToTheMillisecond() throws {
        func ended(_ ms: Int64) -> [EvidenceJSON.Member] { [member("endDate", .int(1_793_000_000_000 + ms))] }
        func exact(_ ms: Int64) -> String { time(1_793_000_000_000 + ms, "yyyy-MM-dd HH:mm:ss.SSS xxx") }
        XCTAssertEqual(try lines([ended(800)], last: ended(100)), [
            "  an earlier signed revision said otherwise: ended (revision 1: “\(exact(800))”; revision 2: “\(exact(100))”)", Self.askTheSender,
        ])
        XCTAssertEqual(try lines([ended(100)], last: ended(800)), [
            "  added or updated since an earlier signed revision: ended (revision 1: “\(exact(100))”; revision 2: “\(exact(800))”)",
        ])
    }

    // MARK: - The first line, the KEYS line and the words under PASS

    /// For every layout the first line says the name is not signed: the phone's (the folder inside the ZIP), a ZIP whose
    /// files lie at its root (its own name), a folder given, and the one bundle folder inside a folder given.
    func testTheFirstLineSaysTheNameIsNotSigned() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let zip = base.appendingPathComponent("Renamed after it left the phone.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", folder.path, zip.path])
        let flat = base.appendingPathComponent("Its files at its root.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", folder.path, flat.path])
        for (target, name) in [(zip, folder.lastPathComponent), (flat, flat.lastPathComponent), (folder, folder.lastPathComponent),
                               (folder.deletingLastPathComponent(), folder.lastPathComponent)] {
            let outcome = MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
            XCTAssertTrue(outcome.text.hasPrefix("Malinois evidence check of \(name) (this name is not signed)\n"), outcome.text)
        }
    }

    /// "an App Store build", not "a App Store build"; the other kinds of build take "a".
    func testTheKeysLineSaysAnAppStoreBuild() {
        XCTAssertEqual(MalinoisVerifier.channel(4, "92"), "; an App Store build, build 92")
        XCTAssertEqual(MalinoisVerifier.channel(2, nil), "; a TestFlight build")
        XCTAssertEqual(MalinoisVerifier.channel(3, nil), "; a development build")
    }

    /// What the ZIP shows in full, and two more things a pass cannot show.
    func testThePassWordsSayWhatTheZIPShowsInFull() {
        XCTAssertTrue(MalinoisVerifier.passWords.contains("up to the export. The ZIP shows in full the record and the status "
                                                          + "entries the phone included with it, and the other records in it "
                                                          + "only as fingerprints.\n"))
        XCTAssertTrue(MalinoisVerifier.passWords.contains("what the event means; whether a record ever left the phone; whether "
                                                          + "the status entries included are all of its armed session's; that "
                                                          + "the phone was not compromised"))
    }

    // MARK: - Helpers

    private var testAppHash: Data { TestApp.sha256(Data(TestApp.id.utf8)) }

    private func member(_ key: String, _ value: EvidenceJSON) -> EvidenceJSON.Member { EvidenceJSON.Member(key, value) }

    private func time(_ ms: Int64, _ format: String = "yyyy-MM-dd HH:mm:ss xxx") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1_000))
    }

    private func revision(_ number: Int64, facts: [EvidenceJSON.Member]) -> EvidenceForm.Statement {
        .record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.15 (93)",
                                    facts: facts,
                                    attachments: [EvidenceForm.Attachment(name: "primary", digest: EvidenceHash.digest(of: photo))]))
    }

    private func export(_ number: Int64, shown: [EvidenceForm.KeyCounters]) -> EvidenceForm.Statement {
        .export(EvidenceForm.Export(record: shared, revision: number, signedAt: 1_793_000_009_000, app: "1.15 (93)", shown: shown))
    }

    /// A passing bundle whose one revision of the shared record signs `facts`, checked against its root.
    private func check(facts: [EvidenceJSON.Member]) throws -> MalinoisVerifier.Outcome {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1, facts: facts), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        return MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
    }

    /// A passing bundle, its folder named as Share names it.
    private func bundle(_ phone: TestPhone) throws -> URL {
        let key = try phone.certifyKey()
        try phone.sign(revision(1, facts: [member("startDate", .int(1_793_000_000_000))]), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        return try written(phone)
    }

    private func written(_ phone: TestPhone) throws -> URL {
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-12-05 1415", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        return folder
    }

    private func rootFile(_ phone: TestPhone) throws -> URL {
        let file = base.appendingPathComponent("root-\(UUID().uuidString).pem")
        let body = phone.chain.rootDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        try Data("-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n".utf8).write(to: file)
        return file
    }

    private func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
    }
}
#endif
