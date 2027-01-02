//
//  Item290ICloudStandIn.swift
//  MalinoisTests
//
//  BACKLOG item 290, the audit's gaps on iCloud (docs/verification/1.17-test-gaps.md): what one iCloud account holds, its records and
//  its alerts, for the tests in which one phone sends and another reads. It answers the uploader's real operations through the
//  Debug seams that take them in place of the database, and does what each one asks: the filter, the order and the size of a page
//  are the query's own, so a pull that asks for the wrong thing gets the wrong thing.
//
//  A page that is full ends the query, unless a test gives the stand-in a pointer to hand back for the rest (`pointer`): CloudKit
//  offers no way to make one, so it is read from an archive (`madeUpPointer`).
//

import CloudKit
@testable import Malinois

@MainActor
final class ICloudStandIn {
    /// What becomes of an operation.
    enum Answer {
        /// It is done, each record or alert answered by itself.
        case does
        /// Each record or alert is refused, and the operation ends as a success: CloudKit's Swift layer makes that of a partial failure.
        case refusesEach(CKError.Code)
        /// It fails as a whole.
        case fails(CKError.Code)
        /// It fails as a whole, and iCloud asks not to be asked again for so many seconds.
        case asksToWait(TimeInterval)
        /// It ends as a success without a word on any record or alert, as on 2026-08-28 (`CloudExfiltrator.saveError`).
        case endsWithoutAWord
        /// It never ends.
        case silent
    }

    /// The account's records, in the order they were created.
    private(set) var records: [CKRecord] = []
    /// The account's alerts (its subscriptions).
    var alerts: [CKSubscription] = []
    /// Every operation handed over, in order.
    private(set) var asked: [CKDatabaseOperation] = []
    /// Those that save or delete records, and those that save or delete alerts.
    var recordChanges: [CKModifyRecordsOperation] { asked.compactMap { $0 as? CKModifyRecordsOperation } }
    var alertChanges: [CKModifySubscriptionsOperation] { asked.compactMap { $0 as? CKModifySubscriptionsOperation } }
    /// What becomes of the next ones.
    var answer: (CKDatabaseOperation) -> Answer = { _ in .does }
    /// The names of records that a query finds and iCloud then can't hand over.
    var cannotHandOver: Set<String> = []
    /// What a full page hands back where there is more; with none, a full page ends the query. It says nothing of the place it points
    /// to: the stand-in keeps the rest of the last query itself.
    var pointer: CKQueryOperation.Cursor?
    private var rest: [CKRecord] = []

    /// `cloud`'s operations come here from now on.
    func serve(_ cloud: CloudExfiltrator) {
        cloud.saveAttemptForTesting = nil
        cloud.submitForTesting = { self.change($0) }
        cloud.beatSubmitForTesting = { self.change($0) }
        cloud.armCheckSaveForTesting = nil
        cloud.armCheckDeleteForTesting = nil
        cloud.armCheckSubmitForTesting = { self.change($0) }
        cloud.existingSubscriptionsForTesting = nil
        cloud.subscriptionSaveForTesting = nil
        cloud.subscriptionSaveSubmitForTesting = { self.changeAlerts($0) }
        cloud.subscriptionDeleteSubmitForTesting = { self.changeAlerts($0) }
        cloud.readSubmitForTesting = { self.read($0) }
    }

    /// A record arrives: a new one is the newest, and one that is there already keeps its place, as its creation date stays.
    func keep(_ record: CKRecord) {
        if let place = records.firstIndex(where: { $0.recordID == record.recordID }) {
            records[place] = record
        } else {
            records.append(record)
        }
    }

    /// `event`'s record is deleted, as iOS Settings does with all of Malinois's data in iCloud.
    func lose(_ event: Event) {
        let names = CloudExfiltrator.cloudRecordNames(for: event)
        records.removeAll { names.contains($0.recordID.recordName) }
    }

    /// A pointer to the rest of a query. CloudKit makes them alone, but reads one back from an archive: this archive says that it
    /// holds one, and holds nothing.
    static func madeUpPointer() throws -> CKQueryOperation.Cursor {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.setClassName(NSStringFromClass(CKQueryOperation.Cursor.self), for: Nothing.self)
        archiver.encode(Nothing(), forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        guard let pointer = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKQueryOperation.Cursor.self, from: archiver.encodedData) else {
            throw CocoaError(.coderValueNotFound)
        }
        return pointer
    }

    /// With a name of its own, which an archive needs.
    @objc(ICloudStandInNothing) private final class Nothing: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        override init() { super.init() }
        init?(coder: NSCoder) { super.init() }
        func encode(with coder: NSCoder) {}
    }

    // MARK: - The operations

    /// Answers `operation`: `each` tells its records or alerts what became of them (nil: done), and `end` ends it.
    private func reply(to operation: CKDatabaseOperation, each: ((any Error)?) -> Void, end: (Result<Void, any Error>) -> Void) {
        asked.append(operation)
        switch answer(operation) {
        case .does:
            each(nil)
            end(.success(()))
        case .refusesEach(let code):
            each(CKError(code))
            end(.success(()))
        case .fails(let code):
            end(.failure(CKError(code)))
        case .asksToWait(let seconds):
            end(.failure(CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: seconds])))
        case .endsWithoutAWord:
            end(.success(()))
        case .silent:
            break
        }
    }

    private func said<Value>(_ value: Value, unless refusal: (any Error)?) -> Result<Value, any Error> {
        if let refusal { return .failure(refusal) }
        return .success(value)
    }

    private func change(_ operation: CKModifyRecordsOperation) {
        reply(to: operation, each: { refusal in
            for record in operation.recordsToSave ?? [] {
                if refusal == nil { keep(record) }
                operation.perRecordSaveBlock?(record.recordID, said(record, unless: refusal))
            }
            for id in operation.recordIDsToDelete ?? [] {
                if refusal == nil { records.removeAll { $0.recordID == id } }
                operation.perRecordDeleteBlock?(id, said((), unless: refusal))
            }
        }, end: { operation.modifyRecordsResultBlock?($0) })
    }

    private func changeAlerts(_ operation: CKModifySubscriptionsOperation) {
        reply(to: operation, each: { refusal in
            for alert in operation.subscriptionsToSave ?? [] {
                if refusal == nil {
                    alerts.removeAll { $0.subscriptionID == alert.subscriptionID }
                    alerts.append(alert)
                }
                operation.perSubscriptionSaveBlock?(alert.subscriptionID, said(alert, unless: refusal))
            }
            for id in operation.subscriptionIDsToDelete ?? [] {
                if refusal == nil { alerts.removeAll { $0.subscriptionID == id } }
                operation.perSubscriptionDeleteBlock?(id, said((), unless: refusal))
            }
        }, end: { operation.modifySubscriptionsResultBlock?($0) })
    }

    /// A pull's query, records asked for by their names, and the listing of the alerts. A read of any other kind gets no answer.
    private func read(_ operation: CKDatabaseOperation) {
        if let query = operation as? CKQueryOperation { find(query) }
        if let fetch = operation as? CKFetchRecordsOperation { hand(fetch) }
        if let listing = operation as? CKFetchSubscriptionsOperation { list(listing) }
    }

    private func find(_ operation: CKQueryOperation) {
        var found = rest   // what a pointer points to
        if let query = operation.query {
            found = records.filter { $0.recordType == query.recordType && query.predicate.evaluate(with: $0) }
            if let order = query.sortDescriptors?.first, order.key == "creationDate", !order.ascending { found.reverse() }
        }
        let page = found.prefix(operation.resultsLimit)
        rest = Array(found.dropFirst(page.count))
        let next = rest.isEmpty ? nil : pointer
        reply(to: operation, each: { refusal in
            for record in page {
                let lost: (any Error)? = cannotHandOver.contains(record.recordID.recordName) ? CKError(.internalError) : nil
                operation.recordMatchedBlock?(record.recordID, said(record, unless: refusal ?? lost))
            }
        }, end: { result in operation.queryResultBlock?(result.map { _ in next }) })
    }

    private func hand(_ operation: CKFetchRecordsOperation) {
        reply(to: operation, each: { refusal in
            for id in operation.recordIDs ?? [] {
                let record = records.first { $0.recordID == id }
                let answer: Result<CKRecord, any Error> = record.map { said($0, unless: refusal) }
                    ?? .failure(refusal ?? CKError(.unknownItem))
                operation.perRecordResultBlock?(id, answer)
            }
        }, end: { operation.fetchRecordsResultBlock?($0) })
    }

    private func list(_ operation: CKFetchSubscriptionsOperation) {
        reply(to: operation, each: { refusal in
            for alert in alerts { operation.perSubscriptionResultBlock?(alert.subscriptionID, said(alert, unless: refusal)) }
        }, end: { operation.fetchSubscriptionsResultBlock?($0) })
    }
}
