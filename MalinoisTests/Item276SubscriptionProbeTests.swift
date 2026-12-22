//
//  Item276SubscriptionProbeTests.swift
//  MalinoisTests
//
//  BACKLOG 276's neon-5 (Gemini 4 Neon's finding on 1.15; RULED: one run against iCloud's Development environment
//  first): when an alert subscription the account holds has another shape (`CloudExfiltrator.Shape`: another record
//  type, filter or firing), 1.15's repair saves the right one over the same ID (`subscriptionsToSave`). Does iCloud take
//  that save, and does the subscription then have the right shape? And does deleting it first, then saving, work?
//
//  A device probe, not a test of the suite: with no MALINOIS_NEON5_PROBE=1 in its environment the class contributes no
//  test at all (`defaultTestSuite`), so a run of the suite on the simulator meets none, not even a skipped one. On the
//  iPhone Air, `run-neon5-probe-air.zsh` in 1.16's evidence folder runs it alone, with the variable passed to the test
//  runner. It works in the Development environment of the signed-in account's private database (a development build's),
//  on one subscription ID of its own, never the app's: it makes that ID with a wrong shape, saves the right shape over it,
//  reads back what iCloud holds, deletes it and saves it again, reads back again, and deletes it. Three wrong shapes, each
//  on a record type the app already has subscriptions on: a filter that matches nothing (Neon's case), a firing on
//  changes instead of new records, and the disarm record's type in place of the tamper record's. Its subscriptions send no
//  alert (no sentence, no sound), and it writes no record. Results are printed as NEON5-PROBE lines, which the script
//  gathers; the account's own subscriptions are listed before and after, to show they are untouched.
//

import CloudKit
import XCTest
@testable import Malinois

/// The probe's decisions, apart from iCloud, so that a class that runs on the simulator checks them
/// (`Item276ProbeRulesTests`; BACKLOG 276's f5w10 to f5w12, gpt6.3-astra's end look at 1b9f7b6).
enum Neon5ProbeRules {
    /// Whether the probe's ID is on the account: confirmed gone, there, or not known.
    enum Presence: Equatable, Sendable { case gone, present, unknown }

    /// What making a wrong shape came to: iCloud holds it, or the case is inconclusive.
    enum Setup: Equatable, Sendable { case made, inconclusive }

    /// One wrong shape's result: inconclusive, or whether each repair left the right shape.
    enum ShapeResult: Equatable, Sendable { case inconclusive, probed(inPlace: Bool, deleteThenSave: Bool) }

    /// The counts the probe prints: the repairs that worked, of the shapes probed, and the shapes left out.
    struct Tally: Equatable, Sendable {
        let inPlace: Int
        let deleteThenSave: Int
        let probed: Int
        let inconclusive: Int
    }

    /// A step that ran out of time.
    struct NoAnswer: Error, CustomStringConvertible {
        let seconds: TimeInterval
        var description: String { "no answer in \(seconds) s" }
    }

    /// Whether the probe's ID is on the account, from the final lookup and the final list, if it was read (f5w10). There,
    /// when either found it. Gone only when iCloud says so: the lookup's "no such item", or a list read in full that lacks
    /// it. A lookup that failed otherwise, with no list read, leaves it not known: a failed lookup is never "gone".
    static func presence(lookupFound: Bool, lookupError: Error?, list: [String]?, id: String) -> Presence {
        if lookupFound || list?.contains(id) == true { return .present }
        if (lookupError as? CKError)?.code == .unknownItem || list != nil { return .gone }
        return .unknown
    }

    /// Whether to delete the probe's ID and look again (f5w10): while it is not confirmed gone, up to `limit` tries, so a
    /// save whose answer was uncertain is cleaned up too.
    static func triesCleanupAgain(after presence: Presence, attempt: Int, limit: Int) -> Bool {
        presence != .gone && attempt < limit
    }

    /// What making a wrong shape came to (f5w11): made only when iCloud took the save and the shape read back is that
    /// wrong shape; a refusal, nothing read back, or another shape read back leave the case inconclusive.
    static func setup(madeError: Error?, readBack: CloudExfiltrator.Shape?, wrong: CloudExfiltrator.Shape) -> Setup {
        madeError == nil && readBack == wrong ? .made : .inconclusive
    }

    /// The counts (f5w11): the repairs that worked, of the shapes probed; the inconclusive ones apart, out of the count.
    static func tally(_ results: [ShapeResult]) -> Tally {
        var inPlace = 0, deleteThenSave = 0, probed = 0, inconclusive = 0
        for result in results {
            switch result {
            case .inconclusive:
                inconclusive += 1
            case let .probed(place, fresh):
                probed += 1
                if place { inPlace += 1 }
                if fresh { deleteThenSave += 1 }
            }
        }
        return Tally(inPlace: inPlace, deleteThenSave: deleteThenSave, probed: probed, inconclusive: inconclusive)
    }

    /// `work`, with a limit of `seconds` (f5w12): a race whose loser runs on, as the app's own reads are, so a call that
    /// ignores its cancellation (CloudKit's before iOS 27) cannot make the step outlast its limit; the loser is asked to stop
    /// and its late answer is dropped.
    static func withLimit<T: Sendable>(seconds: TimeInterval,
                                       _ work: @escaping @Sendable () async throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { (cont: CheckedContinuation<Result<T, Error>, Never>) in
            let first = FirstAnswer()
            let worker = Task {
                let result: Result<T, Error>
                do { result = .success(try await work()) } catch { result = .failure(error) }
                if first.claim() { cont.resume(returning: result) }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                guard first.claim() else { return }
                worker.cancel()
                cont.resume(returning: .failure(NoAnswer(seconds: seconds)))
            }
        }
    }
}

/// The first answer of a race, claimed once (`Neon5ProbeRules.withLimit`).
private final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}

@MainActor
final class Item276SubscriptionProbeTests: XCTestCase {

    nonisolated private static let probeID = "malinois-probe-neon5-sub"
    nonisolated private static var enabled: Bool { ProcessInfo.processInfo.environment["MALINOIS_NEON5_PROBE"] == "1" }

    /// Without the probe's variable, no test: the simulator suite meets none.
    nonisolated override static var defaultTestSuite: XCTestSuite {
        enabled ? super.defaultTestSuite : XCTestSuite(name: "Item276SubscriptionProbeTests (the device probe, off)")
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The answer of one step: "OK", or the error iCloud gave, by its code's number and name.
    private static func describe(_ error: Error?) -> String {
        guard let error else { return "OK" }
        if let ck = error as? CKError {
            var words = "CKError \(ck.errorCode) (\(ck.code))"
            if let partial = ck.partialErrorsByItemID, !partial.isEmpty {
                words += " partial: " + partial.map { "\($0.key): \(($0.value as? CKError).map { "\($0.errorCode) (\($0.code))" } ?? "\($0.value)")" }
                    .joined(separator: ", ")
            }
            return words
        }
        return "\(error)"
    }

    /// A step's limit: no answer by then is a failure of its own (f5w12).
    nonisolated private static let stepLimit: TimeInterval = 30

    /// `step`, within `stepLimit`, the step returning at its limit though the call ignores its cancellation (f5w12).
    private func step<T: Sendable>(_ name: String, _ step: @escaping @Sendable () async throws -> T) async -> (T?, Error?) {
        switch await Neon5ProbeRules.withLimit(seconds: Self.stepLimit, step) {
        case .success(let value):
            return (value, nil)
        case .failure(let error):
            print("NEON5-PROBE   \(name): \(Self.describe(error))")
            return (nil, error)
        }
    }

    /// Whether the probe's ID is on the account, by the final lookup and the final list (f5w10).
    private func lookForTheProbe(_ database: CKDatabase) async -> Neon5ProbeRules.Presence {
        let id = Self.probeID
        let (found, lookupError) = await step("look for the probe's ID") { try await database.subscription(for: id) }
        let (list, _) = await step("the account's subscriptions") { try await database.allSubscriptions().map(\.subscriptionID) }
        print("NEON5-PROBE subscriptions after: \((list ?? []).sorted())\(list == nil ? " (not read)" : "")")
        return Neon5ProbeRules.presence(lookupFound: found != nil, lookupError: lookupError, list: list, id: id)
    }

    /// A subscription under the probe's ID with `recordType`, `predicate` and `options`, sending no alert.
    nonisolated private static func probe(recordType: String, predicate: NSPredicate,
                                          options: CKQuerySubscription.Options) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(recordType: recordType, predicate: predicate, subscriptionID: probeID,
                                               options: options)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true   // a silent push only; no record is written while it exists
        subscription.notificationInfo = info
        return subscription
    }

    func testTheShapeRepairOnRealICloud() async throws {
        guard Self.enabled else { return }   // belt and braces: the class has no test without the variable
        let identifier = try XCTUnwrap(Bundle.main.bundleIdentifier.map { "iCloud." + $0 }, "no bundle identifier")
        let container = CKContainer(identifier: identifier)
        let database = container.privateCloudDatabase
        print("NEON5-PROBE container \(identifier), the build's environment (a development build: Development)")
        let (status, statusError) = await step("account status") { try await container.accountStatus() }
        print("NEON5-PROBE account status: \(status.map { "\($0.rawValue)" } ?? "none") \(Self.describe(statusError))")
        guard status == .available else { return XCTFail("the iCloud account is not available on this device") }

        let listBefore = await step("the account's subscriptions, before") { try await database.allSubscriptions().map(\.subscriptionID) }
        print("NEON5-PROBE subscriptions before: \((listBefore.0 ?? []).sorted())")

        let tamper = CloudExfiltrator.makeTamperSubscription()
        let disarm = CloudExfiltrator.makeDisarmSubscription()
        let right = Self.probe(recordType: tamper.recordType ?? "", predicate: tamper.predicate,
                               options: tamper.querySubscriptionOptions)
        let wanted = CloudExfiltrator.shape(of: right)
        let wrongs: [(String, CKQuerySubscription)] = [
            ("a filter that matches nothing", Self.probe(recordType: tamper.recordType ?? "", predicate: NSPredicate(value: false),
                                                          options: tamper.querySubscriptionOptions)),
            ("a firing on changes, not new records", Self.probe(recordType: tamper.recordType ?? "", predicate: tamper.predicate,
                                                                options: [.firesOnRecordUpdate])),
            ("the disarm record's type", Self.probe(recordType: disarm.recordType ?? "", predicate: disarm.predicate,
                                                    options: disarm.querySubscriptionOptions)),
        ]
        let id = Self.probeID
        var results: [Neon5ProbeRules.ShapeResult] = []
        for (name, wrong) in wrongs {
            _ = await step("clear the probe's ID") { try await database.deleteSubscription(withID: id) }
            let (_, madeError) = await step("make the wrong shape") { try await database.save(wrong) }
            let (made, _) = await step("read the wrong shape back") { try await database.subscription(for: id) }
            let wrongShape = CloudExfiltrator.shape(of: wrong)
            guard Neon5ProbeRules.setup(madeError: madeError, readBack: made.map(CloudExfiltrator.shape(of:)),
                                        wrong: wrongShape) == .made else {
                print("NEON5-PROBE \(name): INCONCLUSIVE, not counted: iCloud \(madeError == nil ? "took" : "refused") the "
                      + "wrong shape (\(Self.describe(madeError))), and the ID read back as "
                      + "\(made.map { "\(CloudExfiltrator.shape(of: $0))" } ?? "nothing readable")")
                results.append(.inconclusive)
                continue
            }
            let (_, inPlaceError) = await step("save the right shape over it") { try await database.save(right) }
            let (read1, _) = await step("read back") { try await database.subscription(for: id) }
            let shape1 = read1.map(CloudExfiltrator.shape(of:))
            let (_, deleteError) = await step("delete it") { try await database.deleteSubscription(withID: id) }
            let (_, freshError) = await step("save the right shape again") { try await database.save(right) }
            let (read2, _) = await step("read back again") { try await database.subscription(for: id) }
            let shape2 = read2.map(CloudExfiltrator.shape(of:))
            _ = await step("delete the probe") { try await database.deleteSubscription(withID: id) }
            results.append(.probed(inPlace: inPlaceError == nil && shape1 == wanted,
                                   deleteThenSave: deleteError == nil && freshError == nil && shape2 == wanted))
            print("NEON5-PROBE \(name): the save over the same ID \(Self.describe(inPlaceError)), then iCloud had "
                  + "\(shape1.map { $0 == wanted ? "the right shape" : "a wrong shape (\($0))" } ?? "nothing readable"); "
                  + "the delete \(Self.describe(deleteError)), the save \(Self.describe(freshError)), then iCloud had "
                  + "\(shape2.map { $0 == wanted ? "the right shape" : "a wrong shape (\($0))" } ?? "nothing readable")")
        }
        // The probe's ID confirmed gone, the cleanup tried again while it is not, a save whose answer was uncertain
        // included (f5w10).
        var presence = await lookForTheProbe(database)
        var attempt = 1
        while Neon5ProbeRules.triesCleanupAgain(after: presence, attempt: attempt, limit: 3) {
            attempt += 1
            _ = await step("delete the probe again (try \(attempt))") { try await database.deleteSubscription(withID: id) }
            presence = await lookForTheProbe(database)
        }
        let tally = Neon5ProbeRules.tally(results)
        print("NEON5-PROBE RESULT: the save over the same ID repaired \(tally.inPlace) of \(tally.probed) shapes probed; delete, "
              + "then save, repaired \(tally.deleteThenSave) of \(tally.probed); \(tally.inconclusive) inconclusive, not counted; "
              + "the probe's ID " + (presence == .gone ? "is gone" : presence == .present ? "is STILL THERE"
                                                                                       : "could NOT be confirmed gone"))
        XCTAssertEqual(presence, .gone, "the probe's subscription is not confirmed gone from the account")
    }
}
