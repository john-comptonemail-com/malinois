//
//  Item148SweepOrderTests.swift
//  MalinoisTests
//
//  BACKLOG 148 (a reviewer's Tier 2 point, 2026-10-21; the owner's "do the small items"): after an outage the pending
//  sweep handed records out newest first, incidents and status entries alike. Now incidents (interruption records
//  included) go before status entries, so the evidence goes up before the bookkeeping; within each group the order
//  given (the store's, newest first) is kept, and nothing is dropped or doubled. Since 1.17 a disarm or a cancelled
//  countdown goes before the incidents (BACKLOG 290, `UploadRules`; the rest of the order is Item290UploadOrderTests').
//

import XCTest
@testable import Malinois

final class Item148SweepOrderTests: XCTestCase {

    private func event(secondsAgo: TimeInterval, status: String? = nil, interrupted: Bool? = nil) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: status == nil && interrupted == nil ? [.motion] : [],
                     cloudSyncState: .pending, interrupted: interrupted, stateChange: status)
    }

    private func order(_ records: [Event], marks: UploadRules.Marks = UploadRules.Marks()) -> [Event] {
        UploadRules.order(records.map(UploadRules.Work.upload), marks: marks).map(\.event)
    }

    /// The disarm first, then incidents, then the other status entries, each group in the order given.
    func testIncidentsGoBeforeStatusEntriesInTheOrderGiven() {
        let newestStatus = event(secondsAgo: 10, status: "armed")
        let incident = event(secondsAgo: 20)
        let olderStatus = event(secondsAgo: 30, status: "disarmed")
        let interruption = event(secondsAgo: 40, interrupted: true)
        let ordered = order([newestStatus, incident, olderStatus, interruption])
        XCTAssertEqual(ordered.map(\.id), [olderStatus.id, incident.id, interruption.id, newestStatus.id],
                       "the disarm, then incidents and interruptions, then the other status entries, newest first within each")
    }

    /// Nothing is dropped or doubled, whatever the mix and whatever has failed: twelve of each kind, half of them failed, and with them
    /// twelve owed alerts, half of them failed; one alert's own record waits too, a piece of its own.
    func testTheOrderKeepsEveryRecordOnce() {
        let kinds: [String?] = ["armed", nil, "disarmed", "armingCancelled", "reArmSkipped", "interrupted"]
        let records = (0..<72).map { n in
            let kind = kinds[n % kinds.count]
            return kind == "interrupted" ? event(secondsAgo: Double(n * 10), interrupted: true)
                                         : event(secondsAgo: Double(n * 10), status: kind)
        }
        var marks = UploadRules.Marks()
        for (n, record) in records.enumerated() where (n / kinds.count) % 2 == 1 { marks.noteFailure(.upload(record)) }
        let alerts = (0..<11).map { event(secondsAgo: Double(1_000 + $0 * 10), status: "disarmed") } + [records[2]]
        for alert in alerts.prefix(6) { marks.noteFailure(.alert(alert)) }
        let work = records.map(UploadRules.Work.upload) + alerts.map(UploadRules.Work.alert)
        let ordered = UploadRules.order(work, marks: marks).map(\.piece)
        XCTAssertEqual(ordered.count, work.count, "none doubled")
        XCTAssertEqual(Set(ordered), Set(work.map(\.piece)), "none dropped")
    }
}
