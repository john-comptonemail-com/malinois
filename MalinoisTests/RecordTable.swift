//
//  RecordTable.swift
//  MalinoisTests
//
//  The table of every kind of entry (BACKLOG item 290; docs/design/1.17/event-log.md, stage 1, Appendix A and B): what the
//  app saves, sends to iCloud, signs, shows and decides for each record of `TableRecords`, by running the app's own code. No
//  rule of the app's is written again here: each answer comes from the function that gives it in the app, asked with a log
//  or a moment in which its answer shows. The table is kept in `RecordTable.json`, a file of the test bundle, and
//  `Item290RecordTableTests` compares.
//

import CloudKit
import Foundation
@testable import Malinois

@MainActor
enum RecordTable {

    // MARK: - The kept file

    /// One record's row. `cells` has each answer by its question; where `base` names another row, only the answers that differ
    /// from that row's.
    struct Row: Codable, Equatable {
        var base: String?
        var cells: [String: String]
        /// The answers that 1.16 gave otherwise, and why 1.17's differ on purpose. A kind new in 1.17 has 1.16's answers for a kind it
        /// did not know.
        var in116: [String: String]?
        var why: String?
    }

    struct Kept: Codable, Equatable {
        /// The code the table was made from; empty while it has not been made.
        var madeFrom: String
        var rows: [String: Row]
        /// The answers that need a whole store or engine, for the mixes.
        var byRunning: [String: Row]
    }

    static func kept(in bundle: Bundle) throws -> Kept {
        guard let url = bundle.url(forResource: "RecordTable", withExtension: "json") else { throw Problem.noFile }
        return try JSONDecoder().decode(Kept.self, from: Data(contentsOf: url))
    }

    static func text(of table: Kept) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(table)
    }

    enum Problem: Error { case noFile, noRecord(String), notReady(String) }

    /// Each answer that differs, as "record, question: kept ..., now ...", in order of name; nothing when none does.
    static func differences(kept: [String: Row], now: [String: Row]) -> [String] {
        var found: [String] = []
        for name in Set(kept.keys).union(now.keys).sorted() {
            guard let was = kept[name] else { found.append("\(name): a record the table does not have"); continue }
            guard let made = now[name] else { found.append("\(name): in the table, and not made any more"); continue }
            if was.base != made.base { found.append("\(name): compared with \(made.base ?? "nothing"), kept with \(was.base ?? "nothing")") }
            for question in Set(was.cells.keys).union(made.cells.keys).sorted() where was.cells[question] != made.cells[question] {
                let asTheBase = "(as \(was.base ?? made.base ?? "no other row"))"
                found.append("\(name), \(question): kept \(was.cells[question] ?? asTheBase), now \(made.cells[question] ?? asTheBase)")
            }
        }
        return found
    }

    /// `made`, with what the kept table says of 1.16 for each answer that has not changed since.
    static func withItsReasons(_ made: [String: Row], from kept: [String: Row]) -> [String: Row] {
        var rows = made
        for (name, was) in kept {
            guard let in116 = was.in116, var row = rows[name] else { continue }
            let still = in116.filter { row.cells[$0.key] == was.cells[$0.key] }
            if !still.isEmpty {
                row.in116 = still
                row.why = was.why
            }
            rows[name] = row
        }
        return rows
    }

    // MARK: - Held still

    /// The device that sends, and the one that reads its copies.
    static let sender = "iPhone Air"
    static let senderID = UUID(uuidString: "7A1E0000-0000-4000-8000-00000000000A") ?? UUID()
    static let reader = "iPhone 17"
    static let readerID = UUID(uuidString: "7A1E0000-0000-4000-8000-00000000000B") ?? UUID()

    /// This device's name and identifier, the table's while `work` runs.
    static func held<Result>(_ work: () throws -> Result) rethrows -> Result {
        let (name, identifier) = (DeviceInfo.name, DeviceIdentity.overrideForTesting)
        (DeviceInfo.name, DeviceIdentity.overrideForTesting) = (sender, senderID)
        defer { (DeviceInfo.name, DeviceIdentity.overrideForTesting) = (name, identifier) }
        return try work()
    }

    /// `text` with each of `times` named where the app wrote it, in either of its two forms: the time's own text depends on the
    /// phone's language, region and time zone.
    private static func naming(_ times: [String: Date], in text: String) -> String {
        var named = text
        for (name, date) in times.sorted(by: { $0.key < $1.key }) {
            named = named.replacingOccurrences(of: Event.clockText(date), with: "<\(name), date and time>")
            let short = date.formatted(.dateTime.month(.abbreviated).day()) + ", " + date.formatted(date: .omitted, time: .shortened)
            named = named.replacingOccurrences(of: short, with: "<\(name), day and time>")
        }
        return named
    }

    // MARK: - The rows

    /// Every row but those of `askedByRunning`.
    static func made() throws -> [String: Row] {
        try held {
            var rows: [String: Row] = [:]
            for record in TableRecords.all {
                try add(record, to: &rows)
            }
            for record in TableRecords.withEveryField {
                try add(record, to: &rows)
                for (name, saved) in try withOneFieldChanged(record.event) {
                    try addAsRead(saved, named: "\(record.name): \(name)", like: record, to: &rows)
                }
            }
            guard let trip = TableRecords.withEveryField.first, let copy = TableRecords.withEveryField.dropFirst().first else {
                throw Problem.noRecord("every field")
            }
            let oldest = try object(of: trip.event).filter { TableRecords.theOldestForm.contains($0.key) }
            try addAsRead(oldest, named: "every field, a trip: only the seven values every version saved", like: trip, to: &rows)
            for (name, changes) in TableRecords.savedByAnOlderVersion {
                let saved = try object(of: copy.event).merging(changes) { $1 }
                try addAsRead(saved, named: "a copy saved by an older version: \(name)", like: copy, to: &rows)
            }
            return rows
        }
    }

    private static func add(_ record: TableRecord, to rows: inout [String: Row]) throws {
        var times = record.times
        if times.isEmpty { times = ["start": record.event.startDate, "end": record.event.endDate] }
        guard rows[record.name] == nil else { throw Problem.noRecord("two records named \(record.name)") }
        let own = Row(cells: try cells(of: record.event, times: times))
        rows[record.name] = own
        guard !record.event.isMirrored else { return }
        for form in record.copies {
            let name = "\(record.name) > \(form.rawValue)"
            guard let copy = try Self.copy(of: record.event, form) else {
                rows[name] = Row(cells: ["read by another device": "refused"])
                continue
            }
            rows[name] = Row(base: record.name, cells: differing(try cells(of: copy, times: times), from: own.cells))
        }
    }

    /// A record read from its saved JSON, as the log reads one.
    private static func addAsRead(_ saved: [String: Any], named name: String, like record: TableRecord,
                                  to rows: inout [String: Row]) throws {
        let data = try JSONSerialization.data(withJSONObject: saved)
        guard let base = rows[record.name] else { throw Problem.noRecord(record.name) }
        guard let event = try? StoredJSON.decode(Event.self, from: data) else {
            rows[name] = Row(base: record.name, cells: ["saved": "cannot be read, and the log with it"])
            return
        }
        let read = CloudExfiltrator.boundedCopy(event.readingTheOldBackupMark)
        var made = try cells(of: read, times: ["start": read.startDate, "end": read.endDate])
        let whole = saved.filter { !($0.value is NSNull) }
        if try spelled(whole) == made["saved"] { made["saved"] = whole.count == saved.count ? "as it was" : "as it was, the null gone" }
        rows[name] = Row(base: record.name, cells: differing(made, from: base.cells))
    }

    private static func differing(_ cells: [String: String], from base: [String: String]) -> [String: String] {
        cells.filter { base[$0.key] != $0.value }
    }

    /// The saved JSON of `event`, once for each of its fields and each thing that can be wrong with one: gone, null, and false, zero or
    /// empty in place of its value (true in place of a false).
    static func withOneFieldChanged(_ event: Event) throws -> [(name: String, saved: [String: Any])] {
        let saved = try object(of: event)
        var changed: [(name: String, saved: [String: Any])] = []
        for (field, value) in saved.sorted(by: { $0.key < $1.key }) {
            var without = saved
            without[field] = nil
            changed.append(("\(field) missing", without))
            func with(_ other: Any, _ name: String) {
                var one = saved
                one[field] = other
                changed.append(("\(field) \(name)", one))
            }
            with(NSNull(), "null")
            switch value {
            case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
                with(!number.boolValue, number.boolValue ? "false" : "true")
            case is NSNumber: with(0, "zero")
            case is String: with("", "empty")
            case is [Any]: with([Any](), "empty")
            case is [String: Any]: with([String: Any](), "empty")
            default: break
            }
        }
        return changed
    }

    static func object(of event: Event) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: Any] else {
            throw Problem.noRecord(event.id.uuidString)
        }
        return object
    }

    /// JSON in one spelling, whatever order its keys were in.
    private static func spelled(_ json: Any) throws -> String {
        String(bytes: try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]), encoding: .utf8) ?? "not text"
    }

    // MARK: - One record's answers

    /// Every answer about one record that needs no store and no engine. A copy is never sent, and Home's list is asked of copies
    /// alone, so each has the answers that are its own.
    private static func cells(of event: Event, times: [String: Date]) throws -> [String: String] {
        var cells = shown(event, times: times)
        cells["saved"] = try spelled(object(of: event))
        cells["signed facts"] = utf8(EvidenceJSON.object(event.evidenceFacts).bytes)
        cells["signed files"] = list(event.evidenceAttachments(primary: nil, secondary: nil).map { file in
            "\(file.name), \(file.digest.bytes) bytes, \(TestApp.hex(file.digest.sha256))"
        })
        let identity = event.evidenceIdentity
        cells["signed identity"] = "\(identity.start.map(String.init) ?? "no start"), \(identity.kind ?? "no kind"), \(identity.interrupted)"
        cells.merge(decided(event)) { $1 }
        if event.isMirrored { cells["ends monitoring, on Home's list"] = onHomesList(event) } else { cells.merge(try sent(event)) { $1 } }
        return cells
    }

    private static func list(_ parts: [String], _ separator: String = "; ") -> String { parts.isEmpty ? "none" : parts.joined(separator: separator) }

    private static func utf8(_ bytes: Data) -> String { String(bytes: bytes, encoding: .utf8) ?? "not text" }

    /// Whether iCloud has it as an entry, by its record's name, and not as an incident.
    private static func isAnEntry(_ event: Event) -> Bool {
        CloudExfiltrator.cloudRecordNames(for: event).first?.hasPrefix("state-") == true
    }

    /// The words, the icon and the row's look.
    private static func shown(_ event: Event, times: [String: Date]) -> [String: String] {
        let alert = AlertRewrite.forTamper(event, deviceName: sender)
        return [
            "words": naming(times, in: event.sensorSummary),
            "share": naming(times, in: event.shareSentence(timestamp: "<when>")),
            "icon": EventRow.placeholderIcon(for: event.stateChange),
            "row cut to": EventRow.summaryLineLimit(for: event).map { "\($0) line" } ?? "never",
            "row red": EventRow.summaryColor(for: event) == nil ? "no" : "yes",
            "duration shown": EventDetailView.showsDuration(for: event) ? "yes" : "no",
            "recording": RecordRules.showsRecording(event) ? event.durationSummary : "none",
            // An entry's record makes no alert, so the app never asks this about one.
            "alert words": isAnEntry(event) ? "none"
                : naming(times, in: alert.body) + (alert.playsSound ? " Sound." : " No sound.") + (alert.timeSensitive ? " Time Sensitive." : ""),
        ]
    }

    /// What goes to iCloud: the record's own names, the record, its photos' records and the alert that iOS makes of it.
    private static func sent(_ event: Event) throws -> [String: String] {
        let names = CloudExfiltrator.cloudRecordNames(for: event)
        let record: CKRecord
        var alerts: [CKRecord]
        if let kind = event.stateChange, names.first?.hasPrefix("state-") == true {
            record = CloudExfiltrator.makeStateRecord(event, kind: kind, deviceName: sender, deviceID: senderID)
            alerts = CloudExfiltrator.disarmSignalWanted(kind: kind) ? [CloudExfiltrator.makeDisarmSignalRecord(event, deviceName: sender)] : []
        } else {
            record = CloudExfiltrator.makeMetaRecord(event, deviceName: sender, thumbnailURL: try thumbnail(of: event))
            alerts = []
        }
        let files = [(event.mediaFilename, event.primaryMediaToken), (event.secondaryMediaFilename, event.secondaryMediaToken)]
            .compactMap { file, token in
                file.map { CloudExfiltrator.makePhotoRecord(event, mediaURL: URL(fileURLWithPath: "/" + $0), suffix: "photo-" + token) }
            }
        let extra = alerts.map(described)
        alerts.append(record)
        let subscriptions = [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription()]
        let bodies = subscriptions.filter { subscription in alerts.contains { $0.recordType == subscription.recordType } }
            .compactMap { $0.notificationInfo?.alertBody }
        return [
            "iCloud names": list(names),
            "iCloud record": described(record),
            "iCloud alert record": list(extra),
            "iCloud alert": list(bodies),
            "iCloud photos": list(files.map(described)),
            "iCloud photos named": list(event.mediaManifest),
            "download asks for": list(CloudExfiltrator.fullMediaRecordNames(for: event.id, manifest: event.downloadManifest)),
            "metadataJSON": event.metadataJSON.map(utf8) ?? "none",
        ]
    }

    /// The questions of Appendix A that need only the record and a few others beside it.
    private static func decided(_ event: Event) -> [String: String] {
        func beside(_ seconds: TimeInterval, _ kind: String? = nil, session: String? = nil) -> Event {
            var other = Event(startDate: event.startDate.addingTimeInterval(seconds), endDate: event.startDate.addingTimeInterval(seconds),
                              triggeredSensors: kind == nil ? [.touch] : [], stateChange: kind)
            other.armedSession = session
            return other
        }
        var answers: [String: String] = [:]
        // Goes up, in a pass that has tried nothing yet: with an entry handed over before it, and a trip on each side of it.
        func handedOut(_ waiting: [Event]) -> [UUID] {
            UploadRules.order(waiting.map(UploadRules.Work.upload), marks: UploadRules.Marks()).map(\.event.id)
        }
        let (entry, trips) = (beside(0, "soundRestored"), [beside(0), beside(0)])
        let order = handedOut([entry, trips[0], event, trips[1]]).filter { $0 != entry.id }
        answers["goes up"] = order.first == event.id ? "before the evidence" : order.last == event.id ? "after the evidence" : "with the evidence"
        // An arm gives up its turn while an end of its armed session still waits, so that no phone sees it armed for good.
        let arm = beside(0, "armed")
        answers["holds back an arm"] = handedOut([event, entry, arm]).filter { $0 != event.id }.first == entry.id ? "yes" : "no"
        var stop = beside(60)
        stop.interrupted = true
        answers["held back by a later end"] = handedOut([stop, entry, event]).filter { $0 != stop.id }.first == entry.id ? "yes" : "no"
        // The Watch, told two hours later.
        let later = event.startDate.addingTimeInterval(7_200)
        answers["alert on the Watch"] = list(WatchAlertRelay.alerts(for: [event], alertsOn: true, now: later).map { alert in
            let when = alert.at == event.startDate ? "at its start" : alert.at == later ? "as it is sent" : "otherwise"
            return "\(alert.kind.rawValue), timed \(when)"
        })
        answers["new until you look"] = EventStore.newRecordCount(in: [event], seen: []) == 1 ? "yes" : "no"
        // Kept for the live session: with thirty older records of each sort before it, past the first ten entries and within the first
        // fifty incidents; and with sixty of each.
        func keptBehind(_ count: Int) -> String {
            var row = event
            row.armedSession = TableRecords.session
            let older = (1...count).flatMap { [beside(-Double($0), session: TableRecords.session),
                                               beside(-Double($0), "soundRestored", session: TableRecords.session)] }
            return EventStore.liveSessionPins([row] + older, liveSession: TableRecords.session).contains(row.id) ? "yes" : "no"
        }
        answers["kept for the live session"] = "behind 30 older of each sort \(keptBehind(30)), behind 60 \(keptBehind(60))"
        answers["shown around an incident in a ZIP"] = inAZip(event) { beside($0, $1, session: $2) }
        // Placed: merged into a log with a newer and an older row.
        let merged = EventStore.merged(local: [beside(60), beside(-60)], incoming: [event])
        answers["placed in the log"] = merged.first?.id == event.id ? "first" : "by its own time"
        answers["only written while disarmed"] = RecordRules.isWrittenOnlyWhileDisarmed(event) ? "yes" : "no"
        answers["stays by its kind"] = event.staysByItsKind ? "yes" : "no"
        answers["may be a missed upload"] = event.mayBeAMissedUpload ? "yes" : "no"
        return answers
    }

    /// Around a trip of the record's armed session, and, for records made before 1.14, which name none, by the log's order: whether
    /// the record is shown, and whether what comes after it still is.
    private static func inAZip(_ event: Event, _ beside: (TimeInterval, String?, String?) -> Event) -> String {
        func shown(session: String?) -> String {
            var row = event
            row.armedSession = session
            let (trip, arm) = (beside(-60, nil, session), beside(-120, "armed", session))
            let after = beside(60, "soundRestored", session)
            let around = EvidenceExporter.watch(around: trip, in: [after, row, trip, arm])
            return "\(around.contains(row.id) ? "yes" : "no"), what follows it \(around.contains(after.id) ? "yes" : "no")"
        }
        return "in its session \(shown(session: TableRecords.session)); before 1.14 \(shown(session: nil))"
    }

    /// Another device's copy, an hour after the same device's arm.
    private static func onHomesList(_ copy: Event) -> String {
        let time = copy.startDate.addingTimeInterval(-3_600)
        var arm = Event(startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced, stateChange: "armed",
                        sourceDevice: copy.sourceDevice)
        arm.sourceDeviceID = copy.sourceDeviceID
        switch Heartbeat.armedOtherDevices([copy, arm], thisDevice: reader, thisDeviceID: readerID).map(\.session) {
        case []: return "yes"
        case [arm.id]: return "no"
        case [copy.id]: return "no, it is an arm"
        default: return "listed twice"
        }
    }

    // MARK: - iCloud's records

    /// The record's type, name and fields, those in the clear apart.
    private static func described(_ record: CKRecord) -> String {
        let encrypted = Set(record.encryptedValues.allKeys())
        func value(_ value: Any?) -> String {
            switch value {
            case let text as String: "\"\(text)\""
            case let date as Date: "at \(date.timeIntervalSince1970)"
            case let number as NSNumber: "\(number)"
            case let asset as CKAsset: "a file, \(asset.fileURL.flatMap { try? Data(contentsOf: $0).count }.map { "\($0) bytes" } ?? "its bytes unread")"
            default: "of another type"
            }
        }
        // The JSON has a cell of its own.
        let secret = encrypted.sorted().map { $0 == "metadataJSON" ? $0 : "\($0)=\(value(record.encryptedValues[$0]))" }
        let clear = record.allKeys().filter { !encrypted.contains($0) }.sorted().map { "\($0)=\(value(record[$0]))" }
        return "\(record.recordType) \(record.recordID.recordName): \(secret.joined(separator: ", "))"
            + (clear.isEmpty ? "" : "; in the clear: \(clear.joined(separator: ", "))")
    }

    /// The thumbnail in a file, as an upload has it; nil without one.
    private static func thumbnail(of event: Event) throws -> URL? {
        guard let data = event.thumbnailData else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("RecordTable-thumbnail.jpg")
        try data.write(to: file)
        return file
    }

    /// The copy that another device's reader makes of `event`; nil when it refuses it.
    static func copy(of event: Event, _ form: TableCopy) throws -> Event? {
        let isEntry = isAnEntry(event)
        let identifier = form == .today ? senderID : nil
        let record = isEntry
            ? CloudExfiltrator.makeStateRecord(event, kind: event.stateChange ?? "", deviceName: sender, deviceID: identifier)
            : CloudExfiltrator.makeMetaRecord(event, deviceName: sender, thumbnailURL: try thumbnail(of: event))
        if form != .today, let json = record.encryptedValues["metadataJSON"] as? String {
            record.encryptedValues["metadataJSON"] = try olderJSON(json, form) as CKRecordValue
        }
        let received = form == .ofVersion10 ? inTheClear(record, isEntry: isEntry) : record
        return isEntry ? CloudExfiltrator.stateEvent(from: received) : CloudExfiltrator.event(from: received)
    }

    /// The JSON as an older version wrote it: 1.0's had eleven facts, and none before 1.15 the identifier.
    private static func olderJSON(_ json: String, _ form: TableCopy) throws -> String {
        guard var payload = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw Problem.noRecord("JSON") }
        payload["deviceID"] = nil
        if form == .ofVersion10 {
            let facts = ["id", "startDate", "endDate", "durationSeconds", "triggeredSensors", "motionPeak", "audioPeak", "deviceName",
                         "capturedOffline", "ownerAttributed", "interrupted"]
            payload = payload.filter { facts.contains($0.key) }
        }
        return try spelled(payload)
    }

    /// The record under 1.0's type and name, every field in the clear, with no revision.
    private static func inTheClear(_ record: CKRecord, isEntry: Bool) -> CKRecord {
        let name = record.recordID.recordName.replacingOccurrences(of: "-v2-", with: "-")
        let old = CKRecord(recordType: isEntry ? CloudExfiltrator.stateRecordType : CloudExfiltrator.metaRecordType,
                           recordID: CKRecord.ID(recordName: name))
        for key in record.encryptedValues.allKeys() where key != "revision" && key != "deviceID" { old[key] = record.encryptedValues[key] }
        // The same file in an asset of its own: CloudKit refuses one asset on two records.
        if let file = (record["thumbnail"] as? CKAsset)?.fileURL { old["thumbnail"] = CKAsset(fileURL: file) }
        return old
    }
}

// MARK: - The answers that need a whole store or engine

extension RecordTable {
    /// Four questions of Appendix A that no function answers for a record alone: they are asked of a real store, or of a whole phone as
    /// the tests build one. Of the mixes only, own and as a copy where a copy can be asked: a full log and an armed phone for each.
    static func askedByRunning() async throws -> [String: Row] {
        var rows: [String: Row] = [:]
        for record in TableRecords.all where record.isAMix {
            rows[record.name] = Row(cells: [
                "counted by the log's limit": try await atTheLimit(record.event),
                "its photo goes first when storage is full": try await whenStorageIsFull(record.event),
                "makes the disarm not a calm one": try await atTheDisarm(record.event),
                "its failed upload sounds the alarm": try await whenItsUploadFails(record.event),
            ])
            guard let copy = try held({ try Self.copy(of: record.event, .today) }) else { continue }
            rows["\(record.name) > \(TableCopy.today.rawValue)"] = Row(cells: [
                "counted by the log's limit": try await atTheLimit(copy),
                "makes the disarm not a calm one": try await atTheDisarm(copy),
            ])
        }
        return rows
    }

    /// Runs `work` with a store folder of its own, inside the test's.
    private static func inAFolderOfItsOwn<Result>(_ work: @MainActor (URL) async throws -> Result) async throws -> Result {
        guard let tests = EventStore.rootOverrideForTesting else { throw Problem.notReady("a test's folder") }
        let folder = tests.appendingPathComponent("RecordTable-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        EventStore.rootOverrideForTesting = folder
        defer { EventStore.rootOverrideForTesting = tests }
        return try await work(folder)
    }

    private static func wait(_ what: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { throw Problem.notReady(what) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private static func save(_ log: [Event], in folder: URL) throws {
        try JSONEncoder().encode(log).write(to: folder.appendingPathComponent("events.json"))
    }

    /// A log with every limit just met (500 incidents, 100 of other devices' beside them, 100 entries, 100 entries of other devices) and the record among
    /// them, newer than half of each: what the launch then removes says which limit counts it, or that it goes before older ones.
    private static func atTheLimit(_ event: Event) async throws -> String {
        try await inAFolderOfItsOwn { folder in
            func rows(_ count: Int, _ kind: String?, of device: String? = nil) -> [Event] {
                (1...count).map { place in
                    let time = event.startDate.addingTimeInterval(-Double(place))
                    return Event(startDate: time, endDate: time, triggeredSensors: kind == nil ? [.touch] : [],
                                 cloudSyncState: device == nil ? .pending : .synced, stateChange: kind, sourceDevice: device)
                }
            }
            let incidents = rows(EventStore.maxIncidentEvents, nil), entries = rows(EventStore.maxAuditEvents, "soundRestored")
            let others = rows(EventStore.maxMirroredAuditEvents, "soundRestored", of: "iPad"), copies = rows(EventStore.maxMirroredIncidentEvents, nil, of: "iPad")
            let pools = [incidents, copies, entries, others]
            let newer: [Event] = pools.flatMap { $0.prefix($0.count / 2) }, older: [Event] = pools.flatMap { $0.suffix($0.count - $0.count / 2) }
            let log = newer + [event] + older
            try save(log, in: folder)
            let store = EventStore()
            store.drainIOForTesting()
            let left = Set(store.events.map(\.id))
            switch log.filter({ !left.contains($0.id) }).map(\.id) {
            case [event.id]: return "it goes before older ones"
            case [incidents[incidents.count - 1].id]: return "with the incidents"
            case [copies[copies.count - 1].id]: return "with other devices' incidents"
            case [entries[entries.count - 1].id]: return "with the entries"
            case [others[others.count - 1].id]: return "with other devices' entries"
            default: return "otherwise"
            }
        }
    }

    /// The record and an older trip, each with a photo, and room for one: whose goes.
    private static func whenStorageIsFull(_ event: Event) async throws -> String {
        try await inAFolderOfItsOwn { folder in
            func withAPhoto(_ record: Event, _ name: String) -> Event {
                var one = record
                (one.mediaFilename, one.primaryCamera) = (name, "front")
                return one
            }
            let record = withAPhoto(event, UUID().uuidString + ".jpg")
            let time = event.startDate.addingTimeInterval(-60)
            let older = withAPhoto(Event(startDate: time, endDate: time, triggeredSensors: [.touch]), UUID().uuidString + ".jpg")
            try save([record, older], in: folder)
            let store = EventStore()
            for name in [record.mediaFilename, older.mediaFilename].compactMap({ $0 }) {
                try Data(count: 100).write(to: store.mediaDirectory.appendingPathComponent(name))
            }
            store.mediaBudgetForTesting = 150
            store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))   // asks for the size limit's pass
            try await wait("the size limit's pass") { store.byteCapPruneIdleForTesting }
            store.drainIOForTesting()
            let withTheirPhoto = Set(store.events.filter { $0.mediaFilename != nil }.map(\.id))
            switch (withTheirPhoto.contains(record.id), withTheirPhoto.contains(older.id)) {
            case (false, true): return "yes"
            case (true, false): return "no"
            default: return "otherwise"
            }
        }
    }

    /// A disarm of a session that the record falls in, the record alone in the log.
    private static func atTheDisarm(_ event: Event) async throws -> String {
        try await inAFolderOfItsOwn { folder in
            try save([event], in: folder)
            let store = EventStore()
            let engine = TestIsolation.trackHeld(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                                  camera: FakeCamera()))
            UserDefaults.standard.removeObject(forKey: MonitoringEngine.calmDisarmsKey)
            engine.noteDisarmForRatingRequest(watchStartedAt: event.startDate.addingTimeInterval(-60))
            store.drainIOForTesting()
            return UserDefaults.standard.integer(forKey: MonitoringEngine.calmDisarmsKey) == 0 ? "yes" : "no"
        }
    }

    /// Whose the first full send of such a record is, as Malinois makes it: a stop's or a departure's gets none until it is tried again.
    private static func firstFullSend(of event: Event) -> FullSend {
        if event.isStateChange { return .ofAStatusEntry }
        if event.isSignalLoss { return .ofASignalLoss }
        return event.interrupted == true ? .again : .ofATrip(after: 0)
    }

    /// An armed phone, online, with the alarm on suspected attack on, on which the record's upload fails on the network.
    private static func whenItsUploadFails(_ event: Event) async throws -> String {
        try await inAFolderOfItsOwn { _ in
            let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
            defer { phone.engine.disarm() }
            guard await Item265Rig.arm(phone) else { throw Problem.notReady("an armed phone") }
            phone.engine.runArmedCheck()   // a connection seen while armed
            try await Task.sleep(nanoseconds: 100_000_000)
            try await wait("the launch's uploads") { !phone.engine.pendingSweepActive }
            phone.enrollment.registerLocalEvent(event)
            let logged = phone.store.add(event)
            phone.saves.answer = { _ in CKError(.networkFailure) }
            await phone.engine.exfiltrate(logged, as: firstFullSend(of: event))
            return phone.engine.escalation == .blackout ? "yes" : "no"
        }
    }
}
