//
//  Item290EveryOrderUploadsTests.swift
//  MalinoisTests
//
//  Every order in which records come, get through and fail, on the rules that say what an upload run sends first (`UploadRules`). Rules 18 to 21
//  of the armed phone:
//
//  18. The order holds each piece that waits, once, and nothing else.
//  19. Never more than five disarms or cancelled countdowns go before a trip that has not been tried yet.
//  20. Even if nothing gets through, each piece has its turn, except for an arm that waits by rule 21.
//  21. An arm goes behind every disarm or stop that still waits and is dated after it, its own or not. Otherwise another device could list the
//      phone as armed.
//
//  What a run does with the order, and that a round which gets nothing through ends after about five pieces, is the coordinator's and not shown here.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderUploadsTests: XCTestCase {

    /// From a phone with nothing to send.
    func testEveryOrderOfTheUploads() {
        var orders = EveryOrder<EveryOrderUploadsPhone>("the uploads")
        orders.walk(from: [EveryOrderUploadsPhone(waiting: [])], length: EveryOrderLength.of(4, night: 5))
        orders.holds(atLeast: 5_000)
    }

    /// Rules 19 and 20 need more pieces than those orders have, so these begin with six and seven that wait.
    func testEveryOrderOfTheUploadsWithManyWaiting() {
        let ends = Array(repeating: EveryOrderUploadsPhone.Thing.aDisarm, count: 5)
        var orders = EveryOrder<EveryOrderUploadsPhone>("the uploads, with many waiting")
        orders.walk(from: [EveryOrderUploadsPhone(waiting: [.aTrip] + ends), EveryOrderUploadsPhone(waiting: [.anArm] + ends, failed: true),
                           EveryOrderUploadsPhone(waiting: [.anotherEntry] + ends + [.aDisarm], failed: true)], length: EveryOrderLength.of(3, night: 4))
        orders.holds(atLeast: 2_000)
    }
}

// MARK: - The phone

/// What waits to be sent, and what has failed.
struct EveryOrderUploadsPhone: EveryOrderPhone {
    enum Thing: String, CaseIterable {
        case aTrip = "a trip"
        case aStop = "a stop"
        case anArm = "an arm"
        case aDisarm = "a disarm"
        case aCancel = "a cancelled countdown"
        case aSkippedReArm = "a re-arm that was declined"
        case anotherEntry = "another entry"
        case theNextLands = "the next upload gets through"
        case itsAlertIsOwed = "the next upload gets through without its alert"
        case theNextFails = "the next upload fails"
        case theClockGoesBack = "the clock is set back an hour"
    }

    let start: String
    /// The newest first, as the log has them.
    private var waiting: [UploadRules.Work] = []
    private var marks = UploadRules.Marks()
    private var minute = 0.0

    init(waiting things: [Thing], failed: Bool = false) {
        start = things.isEmpty ? "nothing that waits" : things.map(\.rawValue).joined(separator: ", ") + (failed ? ", each failed once" : "")
        for thing in things { comes(thing) }
        if failed { for work in waiting { marks.noteFailure(work) } }
    }

    private var order: [UploadRules.Work] { UploadRules.order(waiting, marks: marks) }

    func canHappen(_ thing: Thing) -> Bool {
        switch thing {
        case .theNextLands, .theNextFails: return !waiting.isEmpty
        case .itsAlertIsOwed:
            guard case .upload(let event) = order.first else { return false }
            return UploadRules.kind(of: event) == .disarm
        default: return true
        }
    }

    private mutating func comes(_ thing: Thing) {
        minute += 1
        let at = Date(timeIntervalSince1970: 1_800_000_000 + minute * 60)
        let kind: String? = switch thing {
        case .anArm: "armed"
        case .aDisarm: "disarmed"
        case .aCancel: "armingCancelled"
        case .aSkippedReArm: "reArmSkipped"
        case .anotherEntry: "thermalSerious"
        default: nil
        }
        let event = Event(startDate: at, endDate: at, triggeredSensors: thing == .aTrip ? [.motion] : [], cloudSyncState: .pending,
                          interrupted: thing == .aStop ? true : nil, stateChange: kind)
        waiting.insert(.upload(event), at: 0)
    }

    mutating func happens(_ thing: Thing) -> [String] {
        switch thing {
        case .theNextLands, .itsAlertIsOwed:
            guard let next = order.first, let place = waiting.firstIndex(where: { $0.piece == next.piece }) else { break }
            if thing == .itsAlertIsOwed { waiting[place] = .alert(next.event) } else { waiting.remove(at: place) }
        case .theNextFails:
            if let next = order.first { marks.noteFailure(next) }
        case .theClockGoesBack:
            minute -= 60
        default:
            comes(thing)
        }
        return broken()
    }

    // MARK: Rules 18 to 21

    private func broken() -> [String] {
        var broken: [String] = []
        let order = order, pieces = Set(waiting.map(\.piece))
        if order.count != pieces.count || Set(order.map(\.piece)) != pieces { broken.append("Rule 18: a piece that waits is missing in the order, or stands there twice") }
        let kinds = order.map { UploadRules.kind(of: $0.event) }
        if let trip = order.indices.last(where: { kinds[$0] == .incident && marks.number(order[$0].piece) == nil }),
           kinds[..<trip].filter({ $0 == .disarm }).count > 5 {
            broken.append("Rule 19: more than five disarms go before a trip that was never tried")
        }
        for (place, piece) in order.enumerated() where Self.isAnArm(piece) {
            let behind = order.indices[(place + 1)...].contains { later in
                guard case .upload(let end) = order[later], kinds[later] == .disarm || kinds[later] == .interruption else { return false }
                return end.startDate >= piece.event.startDate
            }
            if behind { broken.append("Rule 21: an arm goes before a disarm or a stop that is dated after it") }
        }
        if !eachHasItsTurn { broken.append("Rule 20: a piece never has its turn while nothing gets through") }
        return broken
    }

    private static func isAnArm(_ work: UploadRules.Work) -> Bool { work.event.stateChange == "armed" }

    /// Nothing gets through: as many rounds of five as there are pieces, or fewer where each has had its turn by then.
    private var eachHasItsTurn: Bool {
        // An arm waits for every end that still waits and is dated after it, by rule 21.
        let ends = waiting.compactMap { work -> Date? in
            guard case .upload(let event) = work, UploadRules.kind(of: event).endsASession else { return nil }
            return event.startDate
        }
        var left = Set(waiting.filter { work in !Self.isAnArm(work) || !ends.contains { $0 >= work.event.startDate } }.map(\.piece))
        var marks = marks
        for _ in waiting where !left.isEmpty {
            for piece in UploadRules.order(waiting, marks: marks).prefix(5) {
                left.remove(piece.piece)
                marks.noteFailure(piece)
            }
        }
        return left.isEmpty
    }

    /// The queue only grows, so these orders are never gone through by their situations.
    var remembered: Int { waiting.count }
}
