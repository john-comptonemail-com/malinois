//
//  Item290StatusKindTests.swift
//  MalinoisTests
//
//  The one list of every kind of status entry (`StatusKind`, ADR 0132). What each kind says and does for the log's row, Home, iCloud and the
//  log's limit while armed is in the table of every kind (`Item290RecordTableTests`) and in `Item290HomeAfterDisarmTests`; here is what
//  neither asks: that the list and the table have the same kinds, that a kind read from its text writes the same text, and the marks that
//  only a full log and a later start show. The kinds are spelled out: the app's constants are what the list is compared with.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290StatusKindTests: XCTestCase {

    /// Every kind in the table, as it is saved.
    private var inTheTable: [String] { (TableRecords.fixedKinds + TableRecords.families).compactMap(\.event.stateChange) }

    private func kinds(marked mark: StatusKind.Marks) -> Set<String> {
        Set(inTheTable.filter { StatusKind($0)?.line.marks.contains(mark) == true })
    }

    /// A kind read from its text writes the same text, or an entry could leave under another one than it was saved with; and a text that no
    /// version writes is no kind.
    func testEveryKindIsInTheListAndWritesTheTextItWasReadFrom() {
        XCTAssertGreaterThan(inTheTable.count, 150, "a control: the table's kinds are read")
        for text in inTheTable { XCTAssertEqual(StatusKind(text)?.text, text) }
        for text in TableRecords.refused { XCTAssertNil(StatusKind(text), "a kind no version writes: \(text)") }
    }

    /// The table spells the fixed kinds out. One added to the list needs a row there, and with it an answer to every question.
    func testTheListHasTheFixedKindsOfTheTableAndNoOther() {
        // These three carry no value either, but the news of iCloud keeps them.
        let news: Set = ["iCloudAccountChanged", "iCloudAccountChangedBackupOff", "iCloudDataReset"]
        XCTAssertEqual(Set(StatusKind.Fixed.allCases.map(\.rawValue)), Set(TableRecords.fixed).subtracting(news))
        for text in news { XCTAssertNotNil(Event.LogNews(kind: text), text) }
    }

    /// Kept on a full log until they are read: tries to get in, a change of the faces or fingers enrolled among them, and, apart from them, what
    /// says that evidence is gone or may not have got out, or that a time was not watched. Of what can come again with the same words only the
    /// first, wrong PINs apart. Kept while their armed session is live: those that stand for what has no entry of its own, or say
    /// what the log lacks. Can be written at a later start: the two on removed records, and the summary of a session that a stop ended.
    func testWhatAFullLogKeepsAndWhatSaysNothingOfWhenMonitoringRan() {
        func family(_ name: String) -> Set<String> { Set(inTheTable.filter { $0.hasPrefix(name + ".") }) }
        let onlyTheFirstTry: Set = ["biometricRefused.log", "biometricRefused.test", "settingOff.biometricUnlock.changed"]
        XCTAssertEqual(kinds(marked: .keptAsATry), family("wrongPIN").union(onlyTheFirstTry))
        let onlyTheFirstLoss = family("iCloudCopiesMissing").union(family("restoredFromBackup")).union(family("iCloudMediaPurgeStopped"))
            .union(family("iCloudMediaPurgeUnconfirmed"))
            .union(["iCloudDataReset", "iCloudAccountChanged", "iCloudAccountChangedBackupOff", "iCloudOffOrSignedOut", "iCloudUnreachable",
                    "iCloudAlertsOff", "iCloudAlertsPartlyOff", "eventsNotSaved", "unsyncedRemoved", "sessionRecordsRemoved", "signaturesMissing",
                    "newSigningKey"])
        XCTAssertEqual(kinds(marked: .keptAsALoss),
                       onlyTheFirstLoss.union(family("timeAway")).union(family("timeAwayBeforeStop")).union(family("signedRecordsGone")))
        XCTAssertEqual(kinds(marked: .onlyTheFirstIsKept), onlyTheFirstTry.union(onlyTheFirstLoss))
        XCTAssertEqual(kinds(marked: .keptWhileArmed), ["sessionRecordsRemoved", "uploadAllowanceReached", "lapsesCapped", "coversCapped",
                                                        "soundUnavailableRepeatedly", "visionUnavailableRepeatedly"])
        XCTAssertEqual(kinds(marked: .writtenLater), family("timeAwayBeforeStop").union(["unsyncedRemoved", "sessionRecordsRemoved"]))
        XCTAssertEqual(kinds(marked: .staysOnThisPhone), ["storageLow"])
    }

    /// Each kind has words, and a symbol that iOS has: a name spelled wrong would leave the row's place empty.
    func testEveryKindHasWordsAndASymbolThatIsThere() {
        for text in inTheTable {
            guard let line = StatusKind(text)?.line else { XCTFail("not in the list: \(text)"); continue }
            XCTAssertNotEqual(line.words, Event.kindNotKnownWords, text)
            XCTAssertFalse(line.words.isEmpty, text)
            XCTAssertNotNil(UIImage(systemName: line.icon), "\(text): \(line.icon)")
        }
        XCTAssertNil(UIImage(systemName: "no.such.symbol"), "a control")
    }
}
