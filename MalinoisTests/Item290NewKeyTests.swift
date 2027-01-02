//
//  Item290NewKeyTests.swift
//  MalinoisTests
//
//  After a restore from a backup or a move to a new iPhone, App Attest no longer has the key that signed the events
//  before. The phone learns it at the first signature it asks for, whatever that signature is for: an event, the
//  statement of what a full log removed, the statement that a signed event is gone, or a share. It asks Apple for a new
//  key there and then, once, and signs with it in the same turn. App Attest does not run in the Simulator, so
//  `FakeKeyService` plays it, and what is signed is checked with the verifier's own rules.
//

import DeviceCheck
import Foundation
import Synchronization
import XCTest
@testable import Malinois

@MainActor
final class Item290NewKeyTests: XCTestCase {
    nonisolated private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item290NewKey-\(UUID().uuidString)")
    nonisolated private var media: URL { folder.appendingPathComponent("Media", isDirectory: true) }
    nonisolated private var out: URL { folder.appendingPathComponent("Out", isDirectory: true) }
    nonisolated private var file: EvidenceSignatureFile { EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name)) }
    private let signedAt = TestApp.date(2026, 10, 31, 2, 0)

    override func setUpWithError() throws {
        try super.setUpWithError()
        try makeFolders()
    }

    /// Empty folders, for each test and for each round of a test that has several.
    nonisolated private func makeFolders() throws {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: - An armed session on the new iPhone

    /// The log is full, as it is for most who have used Malinois for a while: the entry of the arming takes the place of the
    /// oldest, so the first thing to be signed is the statement of what the limit removed, before the entry itself. The new
    /// key signs both, at once.
    func testAfterAMoveTheFirstEntryOnAFullLogIsSignedAtOnce() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
        let entries = try XCTUnwrap(file.read())
        XCTAssertEqual(entries.suffix(5).map(\.kind), [.keyPending, .keyLost, .keyCertified, .signature, .signature],
                       "the new key is made and saved before the old one is called lost")
        let second = try secondKey(phone)
        let byTheSecond = try signed(phone).filter { $0.keyID == second.keyID }
        XCTAssertEqual(byTheSecond.compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...2])]],
                       "the new key names the one signature that the limit's removal took, by the old key's name")
        XCTAssertEqual(byTheSecond.compactMap(record), [arming.id], "and signs the arming's entry in the same turn")
        XCTAssertEqual(second.statement.follows, phone.first, "it says which key it follows")
        XCTAssertEqual(phone.accounted.all, [oldest.id], "the store may forget the removal")
        XCTAssertFalse(entries.contains { $0.record == oldest.id }, "and the signature it named has left the file")
    }

    /// Nothing else is needed: Malinois stays on the screen all night, and every entry of the session is signed.
    func testAfterAMoveAWholeSessionOnAFullLogIsSigned() async throws {
        var log = [event(3), event(2), event(1)]
        let phone = try await move(holding: log)
        var session: [UUID] = []
        for minute in 4...9 {
            let new = event(minute), gone = try XCTUnwrap(log.popLast())
            log.insert(new, at: 0)
            session.append(new.id)
            await phone.signer.logWritten(generation: minute, events: log, limitRemoved: removed(gone))
        }
        let second = try secondKey(phone)
        // The limit took the session's first three again, and their signatures with them: the last three are here.
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), Array(session.suffix(3)))
        XCTAssertEqual(try signed(phone).compactMap(absence), [], "nothing is reported as taken out")
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "Apple asked once for each phone's key")
        let offered = await phone.signer.canExport(try XCTUnwrap(session.last))
        XCTAssertTrue(offered, "so Share offers the ZIP")
    }

    /// The first thing signed can also be that a signed event is gone. The new key says so, the event log has its line, and
    /// the entry that came with it is signed in the same turn.
    func testAfterAMoveAnEventThatIsGoneIsNamedWithTheNewKey() async throws {
        let gone = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, gone])
        await phone.signer.logWritten(generation: 1, events: [arming, other])
        let second = try secondKey(phone)
        let byTheSecond = try signed(phone).filter { $0.keyID == second.keyID }
        XCTAssertEqual(byTheSecond.compactMap(absence), [[gone.id]])
        XCTAssertEqual(byTheSecond.compactMap(record), [arming.id])
        XCTAssertEqual(linesOnWhatIsGone(phone), 1, "the event log's line, at once")
        let offered = await phone.signer.canExport(arming.id)
        XCTAssertTrue(offered)
    }

    /// Both at one write: the limit removed one signed event, and another is gone for no reason that the log knows. Each is
    /// said for what it is, once, and the entry is signed, all in the same turn.
    func testAfterAMoveARemovalAndAnEventThatIsGoneAreToldApartAtOneWrite() async throws {
        let taken = event(1), gone = event(2), kept = event(3), arming = event(4)
        let phone = try await move(holding: [kept, taken, gone])   // signed in this order: 1, 2, 3
        await phone.signer.logWritten(generation: 1, events: [arming, kept], limitRemoved: removed(taken))
        let second = try secondKey(phone)
        let byTheSecond = try signed(phone).filter { $0.keyID == second.keyID }
        XCTAssertEqual(byTheSecond.compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...2])]])
        XCTAssertEqual(byTheSecond.compactMap(absence), [[gone.id]])
        XCTAssertEqual(byTheSecond.compactMap(record), [arming.id])
        XCTAssertEqual(byTheSecond.count, 3, "and nothing twice")
        XCTAssertEqual(linesOnWhatIsGone(phone), 1, "one line, for the event that is gone")
        XCTAssertEqual(phone.accounted.all, [taken.id], "the store may forget the removal, and only that")
    }

    /// On a log that isn't full the first signature is the arming's own. The new key is asked for at once, but that entry is
    /// signed at the log's next write, as the disarming's is.
    func testOnALogThatIsNotFullTheFirstEntryIsSignedAtTheNextWrite() async throws {
        let other = event(1), arming = event(2), disarming = event(3)
        let phone = try await move(holding: [other])
        await phone.signer.logWritten(generation: 1, events: [arming, other])
        let second = try secondKey(phone)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), [])
        await phone.signer.logWritten(generation: 2, events: [disarming, arming, other])
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), [disarming.id, arming.id])
    }

    /// While Apple is asked, the log is written again and Malinois comes to the front. Nothing is asked or said twice: one new
    /// key, one statement of what the limit removed, and the later entry is signed after the first.
    func testWhatHappensWhileAppleIsAskedIsTakenInItsTurn() async throws {
        let oldest = event(1), other = event(2), arming = event(3), later = event(4)
        let phone = try await move(holding: [other, oldest])
        let limit = removed(oldest)
        await phone.keys.holdNextAttestation()
        let first = Task { await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: limit) }
        try await waitUntil { await phone.keys.attestRequests.count == 2 }
        let front = Task { await phone.signer.certifyIfNeeded(records: [arming.id, other.id]) }
        for _ in 0..<50 { await Task.yield() }
        await phone.signer.logWritten(generation: 2, events: [later, arming, other], limitRemoved: limit)
        await phone.signer.heardTheLogRead([other.id])
        XCTAssertEqual(try signed(phone).map(\.keyID), [phone.first, phone.first], "nothing is signed before Apple answers")
        await phone.keys.releaseHeldAttestation()
        await first.value
        await front.value
        let second = try secondKey(phone)
        let byTheSecond = try signed(phone).filter { $0.keyID == second.keyID }
        XCTAssertEqual(byTheSecond.compactMap(retired).count, 1)
        XCTAssertEqual(byTheSecond.compactMap(record), [arming.id, later.id])
        XCTAssertEqual(byTheSecond.count, 3)
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "Apple is asked for one new key")
        XCTAssertEqual(phone.accounted.all, [oldest.id])
    }

    /// As the app has it: the store's own log, full, on the new iPhone, and Malinois never leaves the screen.
    func testTheAppsOwnFullLogIsSignedAfterAMoveWithoutLeavingTheScreen() throws {
        TestIsolation.setUp(folderPrefix: "Item290NewKey")
        defer { TestIsolation.tearDown() }
        let switches = EventStore.SwitchesForTesting()
        let chain = try TestAttestationChain()
        let keys = FakeKeyService(chain: chain)
        let old = EventStore(switchesForTesting: switches)
        let url = old.evidenceSignaturesURL
        let read: () -> [EvidenceSignatureFile.Entry] = { EvidenceSignatureFile(url: url).read() ?? [] }
        let oldSigning = EvidenceSigning(store: old, keys: keys, center: NotificationCenter())
        XCTAssertTrue(pump { read().contains { $0.kind == .keyCertified } }, "the old iPhone's key")
        for minute in 1...EventStore.maxAuditEvents { old.add(entry(minute)) }
        let all = Set(old.events.map(\.id))
        XCTAssertEqual(all.count, EventStore.maxAuditEvents)
        XCTAssertTrue(pump { Set(read().compactMap(\.record)) == all }, "the old iPhone's log is signed, every entry")
        old.drainIOForTesting()
        withExtendedLifetime(oldSigning) {}
        // The move: the files come along, the keys do not, and the Keychain's list is this phone's own, still empty.
        let first = try XCTUnwrap(read().first { $0.kind == .keyCertified }?.key)
        let lost = expectation(description: "App Attest has lost the key")
        Task { await keys.lose(first.base64EncodedString()); lost.fulfill() }
        wait(for: [lost], timeout: 60)
        EvidenceSigning.keyListForTesting = TestKeyList()
        let new = EventStore(switchesForTesting: switches)
        let signing = EvidenceSigning(store: new, keys: keys, center: NotificationCenter())   // nobody sends it "came to the front"
        let arming = entry(EventStore.maxAuditEvents + 1)
        new.add(arming)
        XCTAssertEqual(new.limitRemovals.count, 1, "the log is full")
        XCTAssertTrue(pump { read().contains { $0.record == arming.id && $0.key != first } }, "the arming's entry has the new key's signature")
        XCTAssertTrue(pump { new.limitRemovals.isEmpty }, "and the store may forget what the limit removed")
        let byTheNewKey = read().filter { $0.kind == .signature && $0.key != first }.compactMap(\.statement)
        XCTAssertTrue(byTheNewKey.contains { if case .retention? = try? EvidenceForm.read($0) { true } else { false } }, "which the new key names")
        withExtendedLifetime(signing) {}
    }

    // MARK: - The other first signatures

    /// Coming to the front, Malinois names what it could not name before. Where that is the first signature after the move, a
    /// new key is asked for then, not at the next return.
    func testComingToTheFrontAsksForTheNewKeyWhereNamingFindsTheOldOneGone() async throws {
        let gone = event(1), other = event(2)
        let phone = try await move(holding: [other, gone])
        await phone.keys.failNextAssertions([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 1, events: [other])   // gone, and not named: iOS failed for a reason of its own
        await phone.signer.certifyIfNeeded(records: [other.id])
        let second = try secondKey(phone)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(absence), [[gone.id]])
        XCTAssertEqual(linesOnWhatIsGone(phone), 1)
        let offered = await phone.signer.canExport(other.id)
        XCTAssertTrue(offered)
    }

    /// The old key can sign one statement and be refused at the next: here the one that names a signature made and never
    /// kept, right after the one that names the event that is gone. The new key is asked for all the same, at once, and the
    /// event isn't named twice.
    func testComingToTheFrontAsksForTheNewKeyWhereTheNamingSucceedsAndTheNextSignatureIsRefused() async throws {
        let gone = event(1), other = event(2)
        let phone = try await move(holding: [other, gone], losingTheKey: false)
        await phone.keys.failNextAssertions([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 1, events: [other])
        _ = try await phone.keys.generateAssertion(phone.first.base64EncodedString(), clientDataHash: TestApp.sha256(Data()))   // never kept
        await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 1)
        await phone.signer.certifyIfNeeded(records: [other.id])
        XCTAssertEqual(try signed(phone).compactMap(absence), [[gone.id]], "named, once")
        XCTAssertEqual(linesOnWhatIsGone(phone), 1)
        _ = try secondKey(phone)
        let offered = await phone.signer.canExport(other.id)
        XCTAssertTrue(offered)
    }

    /// A share whose sheet was open already when the naming failed: it has its ZIP, signed with the new key, and the ZIP's
    /// check finds nothing wrong but what the ZIP says itself. A sheet opened after the failure offers none, as before.
    func testAShareAlreadyOfferedAsksForTheNewKeyWhereNamingFindsTheOldOneGone() async throws {
        let gone = event(1), other = event(2)
        let phone = try await move(holding: [other, gone])
        await phone.signer.logWritten(generation: 1, events: [other, gone])
        var offered = await phone.signer.canExport(other.id)
        XCTAssertTrue(offered, "nothing shows the loss yet")
        await phone.keys.failNextAssertions([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 2, events: [other])
        offered = await phone.signer.canExport(other.id)
        XCTAssertFalse(offered, "no ZIP at a sheet opened now")
        let made = try await exporter(phone).folder(of: other, log: [other], in: out)
        let bundle = try XCTUnwrap(made, "the open sheet's")
        let second = try secondKey(phone)
        XCTAssertEqual(try signed(phone).last?.keyID, second.keyID)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(absence), [[gone.id]], "named before the export")
        XCTAssertEqual(try check(bundle, phone).sequences.flatMap(\.missing), [])
    }

    /// A share that first joins an older version's statements of what the limit removed: the old key signs that, and is
    /// refused at the statement right after. The new key is asked for there too, and the share has its ZIP.
    func testAShareThatJoinsOlderStatementsAsksForTheNewKeyWhereTheNextSignatureIsRefused() async throws {
        let first = event(1), second = event(2), other = event(3)
        let phone = try await move(holding: [other, second, first], losingTheKey: false) { [self] _, keys in
            let key = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key)
            for (event, counter) in [(second, UInt32(2)), (first, 3)] {   // as 1.14 left them: a statement each
                let statement = EvidenceForm.bytes(.retention(EvidenceForm.Retention(signedAt: 1, app: "1.14 (92)", retired: [
                    EvidenceForm.Retired(keyID: key, counters: [counter...counter])])))
                let assertion = try await keys.generateAssertion(key.base64EncodedString(), clientDataHash: TestApp.sha256(statement))
                XCTAssertTrue(file.append(EvidenceSignatureFile.Entry(kind: .signature, key: key, statement: statement, assertion: assertion)))
                XCTAssertTrue(file.dropSignatures { $0.record == event.id })
            }
        }
        await phone.signer.logWritten(generation: 1, events: [other])
        _ = try await phone.keys.generateAssertion(phone.first.base64EncodedString(), clientDataHash: TestApp.sha256(Data()))   // never kept
        await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 1)
        let snapshot = await phone.signer.export(of: other.id, showing: [other.id])
        XCTAssertEqual(snapshot?.signedExport, true)
        let new = try secondKey(phone)
        XCTAssertEqual(snapshot?.entries.last { $0.kind == .signature }?.key, new.keyID)
        let joined = try signed(phone).filter { retired($0) != nil }
        XCTAssertEqual(joined.map(\.keyID), [phone.first], "joined, once, by the old key")
        XCTAssertEqual(joined.map(\.counter), [7])
        XCTAssertEqual(joined.compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...5])]])
        XCTAssertEqual(try signed(phone).filter { $0.keyID == new.keyID }.count, 1, "the new key signed the share's statement alone")
    }

    /// Where a turn at the log has tried already and had no network, a share asks for nothing: it goes without its ZIP.
    func testAShareWithoutAKeyAsksForNone() async throws {
        let gone = event(1), other = event(2)
        let phone = try await move(holding: [other, gone])
        await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
        await phone.signer.logWritten(generation: 1, events: [other])
        let snapshot = await phone.signer.export(of: other.id, showing: [other.id])
        XCTAssertNil(snapshot)
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "the old iPhone's key, and the one try")
    }

    // MARK: - How often Apple is asked, and what waits

    /// Without a network the new key can't be certified. Apple is asked once, not at each entry of the night; nothing is
    /// signed, and what the limit removed stays owed. Once Malinois comes to the front with a network, the same key is
    /// certified, and what is still in the log is signed.
    func testWithoutANetworkAppleIsAskedOnceUntilMalinoisComesToTheFront() async throws {
        let oldest = event(1), other = event(2)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
        var log = [other]
        for minute in 3...6 {
            log.insert(event(minute), at: 0)
            await phone.signer.logWritten(generation: minute, events: log, limitRemoved: removed(oldest))
        }
        var asked = await phone.keys.attestRequests
        XCTAssertEqual(asked.count, 2, "the old iPhone's key, and one try for the new one")
        XCTAssertEqual(try signed(phone).map(\.keyID), [phone.first, phone.first], "nothing new is signed")
        XCTAssertEqual(phone.accounted.all, [], "and the removal stays owed")
        await phone.signer.certifyIfNeeded(records: log.map(\.id))
        await phone.signer.logWritten(generation: 7, events: log, limitRemoved: removed(oldest))
        asked = await phone.keys.attestRequests
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(asked.last?.key, asked.dropLast().last?.key, "the same key, not another")
        let second = try secondKey(phone)
        XCTAssertEqual(Set(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record)), Set(log.dropLast().map(\.id)))
        XCTAssertEqual(phone.accounted.all, [oldest.id])
        XCTAssertEqual(try signed(phone).compactMap(absence), [], "never reported as taken out")
    }

    /// An App Attest that loses each new key at once, too: one try, and none at the entries that follow. Home says that new events aren't
    /// signed, until Malinois comes to the front and gets a key that signs.
    func testAKeyThatIsLostAgainAtOnceIsNotAskedForAgainAndAgain() async throws {
        let oldest = event(1), other = event(2)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.failNextAssertions(Array(repeating: DCError(.invalidKey), count: 100))
        for minute in 3...6 {
            await phone.signer.logWritten(generation: minute, events: [event(minute), other], limitRemoved: removed(oldest))
        }
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "one for each phone")
        XCTAssertEqual(phone.accounted.all, [])
        XCTAssertEqual(phone.waits.all, [true])
        let last = event(7)
        await phone.keys.failNextAssertions([])
        await phone.signer.certifyIfNeeded(records: [last.id, other.id])
        await phone.signer.logWritten(generation: 7, events: [last, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.waits.all, [true, false])
        XCTAssertEqual(phone.accounted.all, [oldest.id])
    }

    /// Every new key is refused at its first signature, in a turn after the one that brought it: the entry on the new key is a write
    /// of the log itself, so each would bring the next, and a request to Apple with it, while nobody has the phone in hand. A key that
    /// has not signed yet is replaced only once Malinois comes to the front.
    func testAKeyThatNeverSignedIsNotReplacedBeforeMalinoisComesToTheFront() async throws {
        let other = event(1), new = event(2)
        let phone = try await move(holding: [other])
        await phone.keys.failNextAssertions(Array(repeating: DCError(.invalidKey), count: 100))
        func write(_ generations: ClosedRange<Int>) async -> Int {
            for generation in generations { await phone.signer.logWritten(generation: generation, events: phone.lines.events + [new, other]) }
            return await phone.keys.attestRequests.count
        }
        var asked = await write(1...6)
        XCTAssertEqual(asked, 2, "the old iPhone's key, and one in its place")
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind])
        XCTAssertEqual(phone.waits.all, [true])
        await phone.signer.certifyIfNeeded(records: [new.id, other.id])
        asked = await write(7...12)
        XCTAssertLessThanOrEqual(asked, 4, "each return to the front brings two at most")
        XCTAssertEqual(phone.waits.all.last, true)
        await phone.keys.failNextAssertions([])
        await phone.signer.certifyIfNeeded(records: [new.id, other.id])
        _ = await write(13...13)
        XCTAssertEqual(phone.waits.all.last, false)
        XCTAssertTrue(try signed(phone).compactMap(record).contains(new.id))
    }

    /// The new key signs what the limit removed and is refused at the entry: Apple isn't asked a second time in the same turn.
    /// The next return to the front asks, and the entry is signed then. A loss in a later turn is asked for in that turn.
    func testAppleIsAskedForOneNewKeyInATurn() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 3)   // the old key's two refusals, the new one's first signature
        await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
        var asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "one for each phone")
        XCTAssertEqual(phone.accounted.all, [oldest.id], "what the limit removed is signed for")
        await phone.signer.certifyIfNeeded(records: [arming.id, other.id])
        await phone.signer.logWritten(generation: 2, events: [arming, other])
        asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 3)
        XCTAssertEqual(try signed(phone).last.flatMap(record), arming.id)
        await phone.keys.failNextAssertions([DCError(.invalidKey)])
        await phone.signer.logWritten(generation: 3, events: [event(4), arming, other])
        asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 4, "another turn's loss")
    }

    /// Two entries in one write of the log. The old key signs the first, and App Attest loses it before the statement right after,
    /// which names a signature made and never kept. The key isn't asked for the second entry: the file calls it lost, once, and
    /// the new key signs that entry at the next write.
    func testAKeyLostRightAfterAnEntrysSignatureIsNotAskedForTheNextEntry() async throws {
        let other = event(1), first = event(2), second = event(3)
        let phone = try await move(holding: [other], losingTheKey: false)
        _ = try await phone.keys.generateAssertion(phone.first.base64EncodedString(), clientDataHash: TestApp.sha256(Data()))   // never kept
        let before = await phone.keys.assertionRequests
        await phone.keys.holdNextAssertion(after: 1)
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [first, second, other]) }
        try await waitUntil { await phone.keys.assertionRequests == before + 2 }
        await phone.keys.lose(phone.first.base64EncodedString())
        await phone.keys.releaseHeldAssertion()
        await signing.value
        let questions = await phone.keys.assertionRequests
        XCTAssertEqual(questions - before, 3, "the first entry, and the statement twice")
        XCTAssertEqual(try lostKeys(), [phone.first], "once")
        XCTAssertEqual(try signed(phone).compactMap(record), [other.id, first.id])
        await phone.signer.logWritten(generation: 2, events: [first, second, other])
        let new = try secondKey(phone)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == new.keyID }.compactMap(record), [second.id])
    }

    /// A share waits for its turn while Apple is asked in the turn before. It has a turn of its own: the new key, lost again at
    /// once, is followed by another, and the share has its ZIP.
    func testAShareThatWaitedForItsTurnAsksForANewKeyOfItsOwn() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        let limit = removed(oldest)
        await phone.keys.holdNextAttestation()
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: limit) }
        try await waitUntil { await phone.keys.attestRequests.count == 2 }
        let share = Task { await phone.signer.export(of: other.id, showing: [other.id]) }
        for _ in 0..<50 { await Task.yield() }
        await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 2)   // the new key signs the limit's statement and the arming, no more
        await phone.keys.releaseHeldAttestation()
        await signing.value
        let snapshot = await share.value
        XCTAssertEqual(snapshot?.signedExport, true)
        let asked = await phone.keys.attestRequests.count, keys = try certified(phone)
        XCTAssertEqual(asked, 3, "one for the old iPhone, one in each turn")
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(try signed(phone).last?.keyID, keys.last?.keyID)
    }

    /// While the phone is locked, the signature file takes no line: no signature is asked for, so the loss doesn't show, and
    /// Apple isn't asked. The first entry after the unlock finds it, and everything is signed then.
    func testBehindTheLockNothingIsAskedAndTheUnlockMakesUpForIt() async throws {
        let oldest = event(1), other = event(2), locked = event(3), after = event(4)
        let phone = try await move(holding: [other, oldest])
        let before = await phone.keys.assertionRequests
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.url.path)
        await phone.signer.logWritten(generation: 1, events: [locked, other], limitRemoved: removed(oldest))
        let made = await phone.keys.keysMade, assertions = await phone.keys.assertionRequests
        XCTAssertEqual([made, assertions - before], [1, 0], "nothing asked of App Attest or Apple")
        XCTAssertEqual(phone.accounted.all, [])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
        await phone.signer.logWritten(generation: 2, events: [after, locked, other], limitRemoved: removed(oldest))
        let second = try secondKey(phone)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), [after.id, locked.id])
        XCTAssertEqual(phone.accounted.all, [oldest.id])
    }

    /// A line that the event log is owed doesn't wait for Apple's answer, which can take long or never come.
    func testALineOwedToTheEventLogDoesNotWaitForApple() async throws {
        let gone = event(1), oldest = event(2), other = event(3)
        let phone = try await move(holding: [other, oldest, gone]) { old, _ in
            await old.logWritten(generation: 2, events: [other, oldest])   // gone, said in the file, its line not in the log yet
        }
        await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
        await phone.signer.logWritten(generation: 1, events: [event(4), other], limitRemoved: removed(oldest))
        XCTAssertEqual(linesOnWhatIsGone(phone), 1)
        XCTAssertEqual(phone.askedBeforeEachLine, [1], "written before Apple was asked for the new key")
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "and Apple was asked")
    }

    // MARK: - What the new key signs, and what it doesn't

    /// The new key names the signatures that the limit's removal took, and no other of the old key's: a gap that the old
    /// iPhone left stays a gap, which every ZIP's check goes on reporting.
    func testTheNewKeyVouchesForNoGapOfTheOldOnes() async throws {
        let oldest = event(1), other = event(2), later = event(3)
        // On the old iPhone one signature was made and never kept (3), and the statement that names it could not be signed.
        let phone = try await move(holding: [other, oldest]) { [self] old, keys in
            let key = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key).base64EncodedString()
            _ = try await keys.generateAssertion(key, clientDataHash: TestApp.sha256(Data()))
            await keys.failNextAssertions([DCError(.unknownSystemFailure), DCError(.unknownSystemFailure)], after: 1)
            await old.logWritten(generation: 2, events: [later, other, oldest])
        }
        XCTAssertEqual(try signed(phone).map(\.counter), [1, 2, 4], "the gap")
        let log = [event(4), later, other]
        await phone.signer.logWritten(generation: 1, events: log, limitRemoved: removed(oldest))
        let second = try secondKey(phone)
        let statements = try signed(phone).filter { $0.keyID == second.keyID }
        XCTAssertEqual(statements.compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...2])]])
        XCTAssertFalse(statements.contains { if case .unkept? = $0.statement { true } else { false } }, "it names no gap")
        let made = try await exporter(phone).folder(of: later, log: log, in: out)
        XCTAssertEqual(try check(try XCTUnwrap(made), phone).sequences.first { $0.keyID == phone.first }?.missing, [3...3], "the ZIP's check says so")
    }

    /// What the old iPhone's log removed before the move is said again by the new key, since the file holds one statement of
    /// removals (ADR 0114): the old key's leaves with what it named. The ZIP's check finds every signature accounted for.
    func testTheNewKeyRepeatsWhatTheOldIPhoneSaidItsLimitRemoved() async throws {
        let first = event(1), second = event(2), third = event(3), fourth = event(4), arming = event(5)
        let phone = try await move(holding: [third, second, first]) { [self] old, _ in   // signed in this order: 1, 2, 3
            await old.logWritten(generation: 2, events: [fourth, third, second], limitRemoved: removed(first))   // 4 names 3; 5 signs the entry
        }
        XCTAssertEqual(try signed(phone).compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [3...3])]])
        let log = [arming, fourth, third]
        await phone.signer.logWritten(generation: 1, events: log, limitRemoved: removed(second))
        XCTAssertEqual(try signed(phone).compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...4])]],
                       "one statement: this removal, the earlier one, and the statement that named it")
        XCTAssertEqual(try signed(phone).last { retired($0) != nil }?.keyID, try secondKey(phone).keyID)
        let made = try await exporter(phone).folder(of: arming, log: log, in: out)
        let report = try check(try XCTUnwrap(made), phone)
        XCTAssertEqual(report.sequences.flatMap(\.missing), [])
        XCTAssertEqual(report.problems, [])
    }

    /// Where the backup comes from a copy that its developer installed: the new key is of the kind that this phone's copy
    /// gets, and the old certificate stays in the file, so the check of every ZIP goes on saying so.
    func testADevelopmentCopysKeyStaysInTheFileBesideTheNewOne() async throws {
        let oldest = event(1), other = event(2)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.certify(in: TestApp.production)
        await phone.signer.logWritten(generation: 1, events: [event(3), other], limitRemoved: removed(oldest))
        XCTAssertEqual(try certified(phone).map(\.environment), [.development, .production])
        XCTAssertEqual(try secondKey(phone).statement.follows, phone.first)
    }

    /// Another failure of iOS's is no loss: the key stays, Apple isn't asked, and the next entry's turn signs what waited.
    func testAFailureThatIsNoLossAsksForNoNewKey() async throws {
        let oldest = event(1), other = event(2), new = event(3)
        let phone = try await move(holding: [other, oldest], losingTheKey: false)
        await phone.keys.failNextAssertions([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.accounted.all, [])
        await phone.signer.logWritten(generation: 2, events: [new, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.accounted.all, [oldest.id])
        let made = await phone.keys.keysMade
        XCTAssertEqual(made, 1)
    }

    // MARK: - What iOS answers for a key that is gone

    /// An iPhone answered "invalid input" for a key that was gone, however often it was asked, and "invalid key" once the app had
    /// made another. Whichever comes: the first entry on a full log is signed with a new key in the same turn, and the file says
    /// once that the old one is lost.
    func testWhateverIOSAnswersForTheLostKeyTheFirstEntryIsSigned() async throws {
        for loss in FakeKeyService.Loss.allCases {
            try makeFolders()
            let oldest = event(1), other = event(2), arming = event(3)
            let phone = try await move(holding: [other, oldest], answering: loss)
            await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
            let second = try secondKey(phone)
            let byTheSecond = try signed(phone).filter { $0.keyID == second.keyID }
            XCTAssertEqual(byTheSecond.compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...2])]], "\(loss)")
            XCTAssertEqual(byTheSecond.compactMap(record), [arming.id], "\(loss)")
            XCTAssertEqual(second.statement.follows, phone.first, "\(loss)")
            XCTAssertEqual(try lostKeys(), [phone.first], "\(loss)")
            XCTAssertEqual(phone.accounted.all, [oldest.id], "\(loss)")
            let asked = await phone.keys.attestRequests.count, shown = await phone.signer.signingKey()
            XCTAssertEqual(asked, 2, "\(loss)")
            XCTAssertEqual(shown, .certified(second.keyID), "Settings shows the new key: \(loss)")
        }
    }

    /// The same where the share's own signature is the first to be refused: it has its ZIP, whose check finds nothing wrong.
    func testWhateverIOSAnswersForTheLostKeyAShareHasItsZIP() async throws {
        for loss in FakeKeyService.Loss.allCases {
            try makeFolders()
            let other = event(1)
            let phone = try await move(holding: [other], answering: loss)
            await phone.signer.logWritten(generation: 1, events: [other])
            let made = try await exporter(phone).folder(of: other, log: [other], in: out)
            let report = try check(try XCTUnwrap(made, "\(loss)"), phone)
            XCTAssertEqual(report.problems, [], "\(loss)")
            XCTAssertEqual(report.sequences.flatMap(\.missing), [], "\(loss)")
            XCTAssertEqual(try signed(phone).last?.keyID, try secondKey(phone).keyID, "\(loss)")
        }
    }

    /// And where Malinois comes to the front with something to name.
    func testWhateverIOSAnswersForTheLostKeyComingToTheFrontNamesWhatIsGone() async throws {
        for loss in FakeKeyService.Loss.allCases {
            try makeFolders()
            let gone = event(1), other = event(2)
            let phone = try await move(holding: [other, gone], answering: loss)
            await phone.keys.failNextAssertions([DCError(.unknownSystemFailure)])
            await phone.signer.logWritten(generation: 1, events: [other])
            await phone.signer.certifyIfNeeded(records: [other.id])
            let second = try secondKey(phone)
            XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(absence), [[gone.id]], "\(loss)")
            XCTAssertEqual(linesOnWhatIsGone(phone), 1, "\(loss)")
        }
    }

    /// "Invalid input" once, and a signature at the second question: nothing was wrong with the key. That signature is kept like any
    /// other, the key is the same at the next launch, Apple isn't asked, and the ZIP's check finds nothing missing. The key that
    /// was made for the second question waits.
    func testAnInvalidInputThatPassesLeavesTheKeyInUse() async throws {
        let oldest = event(1), other = event(2), new = event(3), later = event(4)
        let phone = try await move(holding: [other, oldest], losingTheKey: false)
        await phone.keys.failNextAssertions([DCError(.invalidInput)])
        await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.accounted.all, [oldest.id], "signed for in the same turn")
        XCTAssertEqual(try signed(phone).map(\.counter), [1, 3, 4], "2 went with the oldest event")
        let shown = await phone.signer.signingKey()
        XCTAssertEqual(shown, .certified(phone.first))
        let again = await launchAgain(phone, holding: [new, other])
        await again.logWritten(generation: 1, events: [later, new, other])
        XCTAssertEqual(try signed(phone).map(\.keyID), Array(repeating: phone.first, count: 4))
        XCTAssertEqual(try lostKeys(), [])
        let made = await phone.keys.keysMade, asked = await phone.keys.attestRequests.count
        XCTAssertEqual([made, asked], [2, 1])
        let bundle = try await exporter(again).folder(of: later, log: [later, new, other], in: out)
        let report = try check(try XCTUnwrap(bundle), phone)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.sequences.flatMap(\.missing), [])
    }

    /// The fault that passes comes again and again: one key waits, no more are made, and Apple is never asked.
    func testAFaultThatPassesAgainAndAgainMakesOneKeyAndAsksAppleForNothing() async throws {
        let other = event(1)
        let phone = try await move(holding: [other], losingTheKey: false)
        var log = [other]
        for minute in 2...5 {
            log.insert(event(minute), at: 0)
            await phone.keys.failNextAssertions([DCError(.invalidInput)])
            await phone.signer.logWritten(generation: minute, events: log)
        }
        XCTAssertEqual(try signed(phone).map(\.counter), [1, 2, 3, 4, 5])
        let made = await phone.keys.keysMade, asked = await phone.keys.attestRequests.count
        XCTAssertEqual([made, asked], [2, 1])
        XCTAssertEqual(try lostKeys(), [])
    }

    /// The key that waited is the next one: when the old key really is gone, in the same launch or the next, whatever iOS answers,
    /// Apple certifies it, and it signs in that very turn.
    func testTheKeyThatWaitedSignsWhereTheOldOneIsGoneLater() async throws {
        for launchesAgain in [false, true] {
            for loss in FakeKeyService.Loss.allCases {
                let what = "\(launchesAgain ? "the next launch" : "the same launch"), \(loss)"
                try makeFolders()
                let oldest = event(1), other = event(2), new = event(3), later = event(4)
                let phone = try await move(holding: [other, oldest], losingTheKey: false)
                await phone.keys.failNextAssertions([DCError(.invalidInput)])
                await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
                let signer = launchesAgain ? await launchAgain(phone, holding: [new, other]) : phone.signer
                await phone.keys.lose(phone.first.base64EncodedString(), answering: loss)
                await signer.logWritten(generation: 2, events: [later, new], limitRemoved: removed(other))
                let made = await phone.keys.keysMade, asked = await phone.keys.attestRequests.count
                XCTAssertEqual([made, asked], [2, 2], what)
                let second = try secondKey(phone)
                XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), [later.id], what)
                XCTAssertEqual(try lostKeys(), [phone.first], what)
                XCTAssertEqual(phone.accounted.all, [oldest.id, other.id], what)
            }
        }
    }

    /// The statement that names a signature never kept meets the fault, and the share goes on with the same key: two statements for
    /// the share, as without the fault, and nothing missing or signed again.
    func testAFaultThatPassesInAShareLeavesNothingMissing() async throws {
        let other = event(1)
        let phone = try await move(holding: [other], losingTheKey: false)
        await phone.signer.logWritten(generation: 1, events: [other])
        _ = try await phone.keys.generateAssertion(phone.first.base64EncodedString(), clientDataHash: TestApp.sha256(Data()))   // never kept
        await phone.keys.failNextAssertions([DCError(.invalidInput)], after: 1)
        let bundle = try await exporter(phone).folder(of: other, log: [other], in: out)
        let report = try check(try XCTUnwrap(bundle), phone)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.sequences.flatMap(\.missing), [])
        XCTAssertEqual(report.sequences.flatMap(\.signedAgain), [])
        XCTAssertEqual(try signed(phone).map(\.counter), [1, 3, 4, 5], "the event, the share's statement, the one never kept named, the share's again")
    }

    /// No new key can be made: nothing is decided. The old key stays in use and isn't called lost, whatever the failure, and the
    /// next entry's turn tries again without a return to the front.
    func testWhereNoNewKeyCanBeMadeTheNextEntryTriesAgain() async throws {
        for failure in [DCError.Code.unknownSystemFailure, .invalidKey, .invalidInput] {
            try makeFolders()
            let oldest = event(1), other = event(2), new = event(3)
            let phone = try await move(holding: [other, oldest])
            await phone.keys.failNextKeys(Array(repeating: DCError(failure), count: 10))
            await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
            XCTAssertEqual(try lostKeys(), [], "\(failure.rawValue)")
            let shown = await phone.signer.signingKey()
            XCTAssertEqual(shown, .certified(phone.first), "\(failure.rawValue)")
            await phone.keys.failNextKeys([])
            await phone.signer.logWritten(generation: 2, events: [new, other], limitRemoved: removed(oldest))
            XCTAssertEqual(try lostKeys(), [phone.first], "\(failure.rawValue)")
            XCTAssertEqual(try signed(phone).filter { $0.keyID != phone.first }.compactMap(record), [new.id], "\(failure.rawValue)")
            XCTAssertEqual(phone.accounted.all, [oldest.id], "\(failure.rawValue)")
        }
    }

    /// The new key is made, and the Keychain refuses the note of it. App Attest has another key then, so the old one's next
    /// question shows that it is lost. The file says so once, and nothing is sent to Apple that isn't noted. The next return to
    /// the front makes up for it, or, where iOS goes on answering "invalid input", the next entry.
    func testWhereTheNewKeyCannotBeSavedItIsMadeUpFor() async throws {
        for loss in [FakeKeyService.Loss.invalidInputUntilAnotherKeyIsMade, .invalidInputForEver] {
            try makeFolders()
            let oldest = event(1), other = event(2), new = event(3)
            let phone = try await move(holding: [other, oldest], answering: loss)
            phone.list.failNextWrites(10)
            await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
            let asked = await phone.keys.attestRequests.count
            XCTAssertEqual(asked, 1, "\(loss)")
            XCTAssertEqual(try lostKeys(), loss == .invalidInputForEver ? [] : [phone.first], "\(loss)")
            phone.list.failNextWrites(0)
            if loss != .invalidInputForEver { await phone.signer.certifyIfNeeded(records: [new.id, other.id]) }
            await phone.signer.logWritten(generation: 2, events: [new, other], limitRemoved: removed(oldest))
            XCTAssertEqual(try lostKeys(), [phone.first], "\(loss)")
            XCTAssertEqual(try signed(phone).filter { $0.keyID != phone.first }.compactMap(record), [new.id], "\(loss)")
            XCTAssertEqual(phone.accounted.all, [oldest.id], "\(loss)")
        }
    }

    /// A key waited when a backup was made, and that backup is restored onto the same iPhone, where the Keychain's list comes back
    /// with it: App Attest has neither key. The old one is lost at the first entry, the one that waited when Apple is asked for
    /// it, each noted once; the next return to the front makes another, and it signs.
    func testAfterARestoreTheKeyThatWaitedIsGoneTooAndTheFrontMakesAnother() async throws {
        let other = event(1), new = event(2), later = event(3)
        let phone = try await move(holding: [other], losingTheKey: false)
        await phone.keys.failNextAssertions([DCError(.invalidInput)])
        await phone.signer.logWritten(generation: 1, events: [new, other])
        let waited = try XCTUnwrap(file.read()?.last { $0.kind == .keyPending }?.key)
        for key in [phone.first, waited] { await phone.keys.lose(key.base64EncodedString()) }
        let again = await launchAgain(phone, holding: [new, other])
        await again.logWritten(generation: 1, events: [later, new, other])
        XCTAssertEqual(try lostKeys(), [phone.first, waited])
        await again.certifyIfNeeded(records: [later.id, new.id, other.id])
        await again.logWritten(generation: 2, events: [later, new, other])
        let third = try secondKey(phone)
        XCTAssertNotEqual(third.keyID, waited)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == third.keyID }.compactMap(record), [later.id])
        XCTAssertEqual(try lostKeys(), [phone.first, waited])
    }

    /// Two losses, one after the other, the second key having signed in between: each key is called lost once, and the third signs.
    func testASecondLossIsNotedAsTheFirstWas() async throws {
        let other = event(1), new = event(2), later = event(3)
        let phone = try await move(holding: [other])
        await phone.signer.logWritten(generation: 1, events: [new, other])
        let second = try secondKey(phone).keyID
        await phone.signer.logWritten(generation: 2, events: [new, other])
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second }.compactMap(record), [new.id])
        await phone.keys.lose(second.base64EncodedString())
        await phone.signer.logWritten(generation: 3, events: [later, new, other])
        XCTAssertEqual(try lostKeys(), [phone.first, second])
        await phone.signer.logWritten(generation: 4, events: [later, new, other])
        let keys = try certified(phone).map(\.keyID)
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == keys.last }.compactMap(record), [later.id])
    }

    /// "Invalid input", and no network: the old key is lost, the file says so, and the new one waits for Apple, who is
    /// asked once. When Malinois comes to the front, in the same launch or the next, Apple certifies that same key.
    func testWithoutANetworkTheKeyThatWasMadeWaitsForMalinoisToComeToTheFront() async throws {
        for launchesAgain in [false, true] {
            try makeFolders()
            let oldest = event(1), other = event(2)
            let phone = try await move(holding: [other, oldest])
            await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
            var log = [other]
            for minute in 3...6 {
                log.insert(event(minute), at: 0)
                await phone.signer.logWritten(generation: minute, events: log, limitRemoved: removed(oldest))
            }
            XCTAssertEqual(try lostKeys(), [phone.first])
            let shown = await phone.signer.signingKey()
            XCTAssertEqual(shown, .waitingForApple)
            let signer = launchesAgain ? await launchAgain(phone, holding: log) : phone.signer
            if !launchesAgain { await signer.certifyIfNeeded(records: log.map(\.id)) }
            await signer.logWritten(generation: 7, events: log, limitRemoved: removed(oldest))
            let second = try secondKey(phone)
            XCTAssertEqual(Set(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record)), Set(log.dropLast().map(\.id)))
            let asked = await phone.keys.attestRequests, made = await phone.keys.keysMade
            XCTAssertEqual(asked.map(\.key).dropFirst(), [second.keyID.base64EncodedString(), second.keyID.base64EncodedString()])
            XCTAssertEqual(made, 2)
            XCTAssertEqual(phone.accounted.all, [oldest.id])
        }
    }

    /// The phone locks between the question and the answer "invalid input": the file could take no word of a new key, so the old
    /// one stays, and the next entry's turn asks again.
    func testAnInvalidInputAsThePhoneLocksIsAskedAgainAtTheNextEntry() async throws {
        let oldest = event(1), other = event(2), new = event(3), later = event(4)
        let phone = try await move(holding: [other, oldest], answering: .invalidInputForEver)
        let before = await phone.keys.assertionRequests
        await phone.keys.holdNextAssertion()
        let limit = removed(oldest)
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: limit) }
        try await waitUntil { await phone.keys.assertionRequests > before }
        try setFileWritable(false)
        await phone.keys.releaseHeldAssertion()
        await signing.value
        let shown = await phone.signer.signingKey(), made = await phone.keys.keysMade
        XCTAssertEqual(shown, .certified(phone.first))
        XCTAssertEqual(made, 1)
        try setFileWritable(true)
        await phone.signer.logWritten(generation: 2, events: [later, new, other], limitRemoved: limit)
        let second = try secondKey(phone)
        XCTAssertEqual(try signed(phone).filter { $0.keyID == second.keyID }.compactMap(record), [later.id, new.id])
        XCTAssertEqual(phone.accounted.all, [oldest.id])
    }

    /// The phone locks between the question and an answer "invalid input" that would pass. App Attest isn't asked again behind the
    /// lock, where the file could not take the signature; the next entry after the unlock is signed with the same key, and no
    /// signature was made in vain.
    func testAnInvalidInputAsThePhoneLocksIsNotAskedAboutBehindTheLock() async throws {
        let other = event(1), new = event(2), later = event(3)
        let phone = try await move(holding: [other], losingTheKey: false)
        let before = await phone.keys.assertionRequests
        await phone.keys.failNextAssertions([DCError(.invalidInput)])
        await phone.keys.holdNextAssertion()
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [new, other]) }
        try await waitUntil { await phone.keys.assertionRequests > before }
        try setFileWritable(false)
        await phone.keys.releaseHeldAssertion()
        await signing.value
        let questions = await phone.keys.assertionRequests
        let made = await phone.keys.keysMade
        XCTAssertEqual([questions - before, made], [1, 1], "not asked again behind the lock, and no key made there")
        try setFileWritable(true)
        await phone.signer.logWritten(generation: 2, events: [later, new, other])
        XCTAssertEqual(try signed(phone).map(\.keyID), Array(repeating: phone.first, count: 3))
        XCTAssertEqual(try signed(phone).map(\.counter), [1, 2, 3])
        XCTAssertEqual(try signed(phone).compactMap(record), [other.id, later.id, new.id])
        XCTAssertEqual(try lostKeys(), [])
    }

    /// A key that was made and waits for Apple can be gone as well. "Invalid input" at its certification sets it aside, so the
    /// next try makes another; it was asked for again and again before, for ever.
    func testAKeyThatIsGoneBeforeItsCertificationIsNotAskedForAgain() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.failNextAttestations([DCError(.invalidInput)])
        await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
        await phone.signer.certifyIfNeeded(records: [arming.id, other.id])
        await phone.signer.logWritten(generation: 2, events: [arming, other], limitRemoved: removed(oldest))
        let asked = await phone.keys.attestRequests
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(Set(asked.map(\.key)).count, 3, "another key each time")
        XCTAssertEqual(try signed(phone).last.flatMap(record), arming.id)
        XCTAssertEqual(phone.accounted.all, [oldest.id])
    }

    /// Apple doesn't certify a key, though nothing was lost: it is given up, and another follows. A ZIP says that the old iPhone's key is
    /// gone, as after a restore, and nothing of the kind of a key that Apple never certified.
    func testAZIPSaysNothingOfAKeyThatAppleNeverCertified() async throws {
        let other = event(1), new = event(2)
        let phone = try await move(holding: [other])
        await phone.keys.failNextAttestations([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 1, events: [new, other])
        await phone.signer.certifyIfNeeded(records: [new.id, other.id])
        await phone.signer.logWritten(generation: 2, events: [new, other])
        let asked = await phone.keys.attestRequests.map(\.key)
        XCTAssertEqual([asked.count, Set(asked).count], [3, 3], "another key each time")
        let made = try await exporter(phone).folder(of: new, log: [new, other], in: out)
        let report = try check(try XCTUnwrap(made), phone)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.notes, [.keyLost(key: phone.first, at: Int64(signedAt.timeIntervalSince1970 * 1_000))])
    }

    /// No other answer counts as a loss, alone or after "invalid input": the key stays, and the next entry's turn makes up for it.
    func testNoOtherAnswerCountsAsALoss() async throws {
        let answers: [[DCError.Code]] = [[.unknownSystemFailure], [.serverUnavailable], [.featureUnsupported],
                                         [.invalidInput, .unknownSystemFailure], [.invalidInput, .serverUnavailable],
                                         [.invalidInput, .featureUnsupported]]
        for answer in answers {
            try makeFolders()
            let oldest = event(1), other = event(2), new = event(3)
            let phone = try await move(holding: [other, oldest], losingTheKey: false)
            await phone.keys.failNextAssertions(answer.map { DCError($0) })
            await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
            let shown = await phone.signer.signingKey()
            XCTAssertEqual(shown, .certified(phone.first), "\(answer)")
            await phone.signer.logWritten(generation: 2, events: [new, other], limitRemoved: removed(oldest))
            XCTAssertEqual(phone.accounted.all, [oldest.id], "\(answer)")
            XCTAssertEqual(try lostKeys(), [], "\(answer)")
            let made = await phone.keys.keysMade, asked = await phone.keys.attestRequests.count
            XCTAssertEqual([made, asked], [answer.count, 1], "a key is made only for a second question: \(answer)")
        }
    }

    // MARK: - What the event log says

    /// After a move the event log has one entry on the new key, in the turn of the first signature. Once the log holds it, nothing more
    /// is said, in this launch or the next.
    func testTheEventLogSaysOnceThatThereIsANewSigningKey() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        XCTAssertEqual(phone.lines.written, [], "nothing shows the loss yet")
        await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind])
        let line = try XCTUnwrap(phone.lines.events.first)
        XCTAssertEqual(phone.lines.first(of: line.id), true, "its first writing")
        XCTAssertEqual(phone.held.last, [line.id], "the log's limit leaves it alone until the file notes it")
        await phone.signer.logWritten(generation: 2, events: [line, arming, other])
        XCTAssertEqual(phone.held.last, [])
        XCTAssertTrue(try signed(phone).compactMap(record).contains(line.id), "signed itself")
        await phone.signer.logWritten(generation: 3, events: [arming, other], limitRemoved: removed(line))
        let again = await launchAgain(phone, holding: [arming, other])
        await again.logWritten(generation: 1, events: [arming, other])
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind])
    }

    /// Malinois stops right after Apple's answer is saved, before the entry is in the log: the next launch writes it, under the same ID and
    /// at the same time, as one written again.
    func testTheEntryOnTheNewKeyOutlivesAStop() async throws {
        let other = event(1), arming = event(2)
        let phone = try await move(holding: [other])
        phone.lines.refuse(true)
        await phone.signer.logWritten(generation: 1, events: [arming, other])
        _ = try secondKey(phone)
        XCTAssertEqual(phone.lines.written, [])
        let owed = try XCTUnwrap(file.read()?.last { $0.kind == .keyCertified })
        phone.lines.refuse(false)
        let again = await launchAgain(phone, holding: [arming, other])
        await again.logWritten(generation: 1, events: [arming, other])
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind])
        let line = try XCTUnwrap(phone.lines.events.first)
        XCTAssertEqual([line.id], owed.records)
        XCTAssertEqual(line.startDate, owed.at)
        XCTAssertEqual(phone.lines.first(of: line.id), false, "written again")
    }

    /// Without a network the entry waits for the certificate: a key that Apple hasn't certified is no new key yet. Two losses have two
    /// entries.
    func testTheEntryOnTheNewKeyComesWithItsCertificateAndOnceForEachLoss() async throws {
        let other = event(1), arming = event(2), later = event(3)
        let phone = try await move(holding: [other])
        await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
        await phone.signer.logWritten(generation: 1, events: [arming, other])
        XCTAssertEqual(phone.lines.written, [])
        await phone.signer.certifyIfNeeded(records: [arming.id, other.id])
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind])
        await phone.signer.logWritten(generation: 2, events: phone.lines.events + [arming, other])
        await phone.keys.lose(try secondKey(phone).keyID.base64EncodedString())
        await phone.signer.logWritten(generation: 3, events: [later] + phone.lines.events + [arming, other])
        XCTAssertEqual(phone.lines.written, [Event.newSigningKeyKind, Event.newSigningKeyKind])
        XCTAssertEqual(Set(phone.lines.ids).count, 2)
    }

    /// No entry for the first key of an installation, nor after a reinstall, which leaves the Keychain's list of the keys before; and none
    /// is made up later for a loss that an earlier version noted and followed with a new key.
    func testThereIsNoEntryForAFirstKeyAReinstallOrAnEarlierVersionsLoss() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain()), list = TestKeyList(), lines = LineWriter()
        func launch(_ events: [Event]) async -> EvidenceSigner {
            let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0, keyList: list)
            await signer.writeLines(with: lines.write)
            await signer.heardTheLogRead(Set(events.map(\.id)))
            await signer.certifyIfNeeded(records: events.map(\.id))
            await signer.logWritten(generation: 1, events: events)
            return signer
        }
        _ = await launch([])
        try makeFolders()
        _ = await launch([])
        XCTAssertEqual(list.current.certified.count, 2, "a control: a first key, and one after the reinstall")
        XCTAssertEqual(lines.written, [])
        // As 1.17 left it: the loss, the new key and its certificate, with no line owed.
        let first = try XCTUnwrap(list.current.certified.last), name = try await keys.generateKey(), key = try XCTUnwrap(Data(base64Encoded: name))
        let statement = EvidenceForm.bytes(.key(EvidenceForm.KeyStatement(keyID: key, signedAt: 1, app: "1.17 (99)", follows: first)))
        let certificate = try await keys.attestKey(name, clientDataHash: TestApp.sha256(statement))
        for line in [EvidenceSignatureFile.Entry(kind: .keyLost, key: first, at: signedAt), .init(kind: .keyPending, key: key, statement: statement),
                     .init(kind: .keyCertified, key: key, attestation: certificate)] { XCTAssertTrue(file.append(line)) }
        let updated = await launch([event(1)])
        let shown = await updated.signingKey()
        XCTAssertEqual(shown, .certified(key))
        XCTAssertEqual(lines.written, [])
    }

    // MARK: - What Home is told

    /// Without a network: Home is told at the first request that failed, not before and not again, and once more when Apple has
    /// certified the key.
    func testHomeIsToldOnceThatNewEventsWaitForAKeyAndOnceThatTheyDoNot() async throws {
        let oldest = event(1), other = event(2)
        let phone = try await move(holding: [other, oldest])
        XCTAssertEqual(phone.waits.all, [], "nothing shows the loss yet")
        await phone.keys.failNextAttestations(Array(repeating: DCError(.serverUnavailable), count: 3))
        await phone.signer.logWritten(generation: 1, events: [event(3), other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.waits.all, [true])
        for _ in 1...2 { await phone.signer.certifyIfNeeded(records: [other.id]) }
        XCTAssertEqual(phone.waits.all, [true])
        await phone.signer.certifyIfNeeded(records: [other.id])
        XCTAssertEqual(phone.waits.all, [true, false])
        XCTAssertEqual(phone.waits.numbers, [1, 2], "each change with its number")
    }

    /// A move with a connection: the new key signs in the same turn, and Home is told nothing.
    func testHomeIsToldNothingWhereTheNewKeySignsAtOnce() async throws {
        let oldest = event(1), other = event(2)
        let phone = try await move(holding: [other, oldest])
        await phone.signer.logWritten(generation: 1, events: [event(3), other], limitRemoved: removed(oldest))
        _ = try secondKey(phone)
        XCTAssertEqual(phone.waits.all, [])
    }

    /// The new key is lost in the turn that asked for it. No second request goes out before Malinois comes to the front, so Home
    /// is told, though none has failed.
    func testHomeIsToldWhereATurnHasNoRequestLeft() async throws {
        let oldest = event(1), other = event(2), arming = event(3)
        let phone = try await move(holding: [other, oldest])
        await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 3)   // the old key's two refusals, the new one's first signature
        await phone.signer.logWritten(generation: 1, events: [arming, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.waits.all, [true])
        await phone.signer.certifyIfNeeded(records: [arming.id, other.id])
        XCTAssertEqual(phone.waits.all, [true, false])
    }

    /// The turn's last try to sign shows that the new key is lost as well, and nothing in that turn is signed after it: a share's own
    /// statement, and the statement on an event that is gone. Home is told there too.
    func testHomeIsToldWhereTheLastSignatureOfATurnShowsTheLoss() async throws {
        for shares in [true, false] {
            try makeFolders()
            let other = event(1), gone = event(2)
            let phone = try await move(holding: shares ? [other] : [gone, other])
            if shares { await phone.signer.logWritten(generation: 1, events: [other]) }
            await phone.keys.failNextAssertions([DCError(.invalidKey)], after: 2)   // the old key's two refusals, the new one's first signature
            if shares {
                let made = await phone.signer.export(of: other.id, showing: [other.id])
                XCTAssertNil(made)
            } else {
                await phone.signer.logWritten(generation: 1, events: [other])
            }
            let asked = await phone.keys.attestRequests.count
            XCTAssertEqual(asked, 2, "one for each phone: \(shares)")
            XCTAssertEqual(phone.waits.all, [true], "\(shares)")
            await phone.signer.certifyIfNeeded(records: [other.id])
            XCTAssertEqual(phone.waits.all, [true, false], "\(shares)")
        }
    }

    /// No new key can be made, or none can be saved: the old one stays in use, though it signs nothing. Malinois tries that once in a
    /// write, not for each event of it, and Home says that new events aren't signed. The next write that can be signed takes it back.
    func testWhereNoNewKeyCanBeMadeHomeIsToldAndItIsTriedOnceInAWrite() async throws {
        for saving in [false, true] {
            try makeFolders()
            let other = event(1), new = [event(4), event(3), event(2)]
            let phone = try await move(holding: [other], answering: .invalidInputForEver)
            if saving { phone.list.failNextWrites(10) } else { await phone.keys.failNextKeys(Array(repeating: DCError(.unknownSystemFailure), count: 10)) }
            for generation in 1...2 {
                let before = await phone.keys.keyRequests
                await phone.signer.logWritten(generation: generation, events: new + [other])
                let tried = await phone.keys.keyRequests - before
                XCTAssertEqual(tried, 1, "\(saving)")
            }
            XCTAssertEqual(phone.waits.all, [true], "\(saving)")
            XCTAssertEqual(try lostKeys(), [], "\(saving)")
            phone.list.failNextWrites(0)
            await phone.keys.failNextKeys([])
            for generation in 3...4 { await phone.signer.logWritten(generation: generation, events: new + [other]) }
            XCTAssertEqual(phone.waits.all, [true, false], "\(saving)")
            XCTAssertEqual(Set(try signed(phone).compactMap(record)), Set(new.map(\.id) + [other.id]), "\(saving)")
        }
    }

    /// A key signs the statement on what the limit removed, and is refused at the event itself: Home is told of the event. The next
    /// write signs it with that same key, and Home is told that too.
    func testASignatureThatIsNoEventsDoesNotSpeakForTheEventAfterIt() async throws {
        let oldest = event(1), other = event(2), new = event(3)
        let phone = try await move(holding: [other, oldest], losingTheKey: false)
        await phone.keys.failNextAssertions([DCError(.invalidInput)], after: 1)
        await phone.keys.failNextKeys([DCError(.unknownSystemFailure)])
        await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: removed(oldest))
        XCTAssertEqual(phone.accounted.all, [oldest.id], "a control: the statement is signed")
        XCTAssertEqual(phone.waits.all, [true])
        await phone.signer.logWritten(generation: 2, events: [new, other])
        XCTAssertEqual(phone.waits.all, [true, false])
        XCTAssertEqual(try signed(phone).map(\.keyID), Array(repeating: phone.first, count: 3))
    }

    /// A fault that passes. A write that ends with it: Home is told. Then a write in which one event is refused and the same key signs
    /// the next: it is taken back, and that turn's own refusal says nothing at its end.
    func testHomeIsToldNothingWhereTheSameKeySignsTheNextEvent() async throws {
        let other = event(1), first = event(2), new = event(3)
        let phone = try await move(holding: [other], losingTheKey: false)
        func write(_ generation: Int, _ events: [Event]) async {
            await phone.keys.failNextAssertions([DCError(.invalidInput)])
            await phone.keys.failNextKeys([DCError(.unknownSystemFailure)])
            await phone.signer.logWritten(generation: generation, events: events)
        }
        await write(1, [first, other])
        XCTAssertEqual(try signed(phone).compactMap(record), [other.id], "a control: nothing new")
        XCTAssertEqual(phone.waits.all, [true])
        await write(2, [new, first, other])
        XCTAssertEqual(try signed(phone).compactMap(record), [other.id, first.id], "a control: one of the two")
        XCTAssertEqual(phone.waits.all, [true, false])
        let shown = await phone.signer.signingKey()
        XCTAssertEqual(shown, .certified(phone.first))
    }

    /// Home is told, and then a key signs the event, but the phone locks before the file has taken the signature. It is saved after the
    /// unlock, with nothing left to sign: that takes the word back too. A key that is lost later in the same turn still has it.
    func testASignatureThatIsSavedLateTakesTheWordBack() async throws {
        for losesTheKey in [false, true] {
            try makeFolders()
            let other = event(1), new = event(2), later = event(3)
            let phone = try await move(holding: [other], losingTheKey: false)
            await phone.keys.failNextAssertions([DCError(.invalidInput)])
            await phone.keys.failNextKeys([DCError(.unknownSystemFailure)])
            await phone.signer.logWritten(generation: 1, events: [new, other])
            let before = await phone.keys.assertionRequests
            await phone.keys.holdNextAssertion()
            let signing = Task { await phone.signer.logWritten(generation: 2, events: [new, other]) }
            try await waitUntil { await phone.keys.assertionRequests > before }
            try setFileWritable(false)
            await phone.keys.releaseHeldAssertion()
            await signing.value
            XCTAssertEqual(phone.waits.all, [true], "\(losesTheKey)")
            try setFileWritable(true)
            if losesTheKey {
                await phone.keys.lose(phone.first.base64EncodedString(), answering: .invalidKey)
                await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
            }
            await phone.signer.logWritten(generation: 3, events: (losesTheKey ? [later] : []) + [new, other])
            XCTAssertEqual(try signed(phone).compactMap(record), [other.id, new.id], "\(losesTheKey)")
            XCTAssertEqual(phone.waits.all, losesTheKey ? [true, false, true] : [true, false], "\(losesTheKey)")
            let asked = await phone.keys.assertionRequests
            XCTAssertEqual(asked - before, losesTheKey ? 2 : 1, "\(losesTheKey)")
        }
    }

    /// A start that could ask Apple for nothing: the Keychain couldn't be read, or the log. Both can be later, while Malinois stays on the
    /// screen, and an entry comes that nothing can sign. Home is told, and Apple is asked as Malinois comes to the front.
    func testHomeIsToldWhereTheStartCouldNotAsk() async throws {
        let other = event(1), new = event(2), later = event(3)
        let phone = try await move(holding: [other])
        await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
        await phone.signer.logWritten(generation: 1, events: [new, other])
        XCTAssertEqual(phone.waits.all, [true], "a control: the loss is saved, no key is certified")
        phone.list.failNextReads(3)
        let again = await launchAgain(phone, holding: [new, other])
        XCTAssertEqual(phone.waits.all, [true], "nothing is known yet")
        for generation in 1...2 { await again.logWritten(generation: generation, events: [later, new, other]) }
        XCTAssertEqual(phone.waits.all, [true, true], "the second start's own word, once")
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "the old iPhone's key, and the one try before")
        await again.certifyIfNeeded(records: [later.id, new.id, other.id])
        XCTAssertEqual(phone.waits.all, [true, true, false])
        // A first start whose log wasn't read yet.
        try makeFolders()
        let waits = WaitsTold(), keys = FakeKeyService(chain: phone.chain)
        let first = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0, waitsForAKeyChanged: waits.handler,
                                   keyList: TestKeyList())
        await first.certifyIfNeeded(records: nil)
        XCTAssertEqual(waits.all, [])
        await first.logWritten(generation: 1, events: [new])
        let made = await keys.keyRequests
        XCTAssertEqual(made, 0)
        XCTAssertEqual(waits.all, [true])
        await first.certifyIfNeeded(records: [new.id])
        XCTAssertEqual(waits.all, [true, false])
    }

    /// An ordinary start is no such case, not for a moment: entries come while Apple is asked, and Home is told nothing, at an
    /// installation's first start or after a stop between a loss and its new key.
    func testHomeIsToldNothingWhileAStartAsks() async throws {
        let other = event(1), new = event(2), later = event(3)
        for isTheFirst in [true, false] {
            try makeFolders()
            let phone = try await move(holding: [other])
            if isTheFirst { try makeFolders() } else {
                await phone.keys.failNextAttestations([DCError(.serverUnavailable)])
                await phone.signer.logWritten(generation: 1, events: [new, other])
            }
            let waits = WaitsTold(), before = await phone.keys.attestRequests.count
            let signer = EvidenceSigner(file: file, keys: phone.keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                        waitsForAKeyChanged: waits.handler, keyList: isTheFirst ? TestKeyList() : phone.list)
            await phone.keys.holdNextAttestation()
            let start = Task { await signer.certifyIfNeeded(records: isTheFirst ? [] : [new.id, other.id]) }
            try await waitUntil { await phone.keys.attestRequests.count > before }
            await signer.logWritten(generation: 1, events: [new, other])
            await signer.logWritten(generation: 2, events: [later, new, other])
            await phone.keys.releaseHeldAttestation()
            await start.value
            await signer.logWritten(generation: 3, events: [later, new, other])
            let shown = await signer.signingKey()
            XCTAssertNotEqual(shown, .waitingForApple, "\(isTheFirst)")
            XCTAssertEqual(waits.all, [], "\(isTheFirst)")
        }
    }

    /// The old key is refused, and its loss can't be saved: the phone locks at that moment, or its storage is full. Nothing is signed,
    /// and Home says so, until the next write notes the loss and gets a new key.
    func testHomeIsToldWhereALossCannotBeSaved() async throws {
        let other = event(1), new = event(2)
        let phone = try await move(holding: [other], answering: .invalidKey)
        let before = await phone.keys.assertionRequests
        await phone.keys.holdNextAssertion()
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [new, other]) }
        try await waitUntil { await phone.keys.assertionRequests > before }
        try setFileWritable(false)
        await phone.keys.releaseHeldAssertion()
        await signing.value
        XCTAssertEqual(try lostKeys(), [])
        XCTAssertEqual(phone.waits.all, [true])
        try setFileWritable(true)
        await phone.signer.logWritten(generation: 2, events: [new, other])
        XCTAssertEqual(phone.waits.all, [true, false])
    }

    /// Malinois comes to the front between the loss and the request for a new key, so the request is the front's, and the turn ends while it
    /// runs. Home is told at once: Apple's answer can take long, or never come. With the answer it is told the other thing.
    func testHomeIsToldWhereATurnEndsWhileTheFrontAsks() async throws {
        let gone = event(1), oldest = event(2), other = event(3)
        let phone = try await move(holding: [other, oldest, gone]) { old, _ in
            await old.logWritten(generation: 2, events: [other, oldest])   // gone, said in the file, its line not in the log yet
        }
        await phone.keys.holdNextAttestation()
        let front = Mutex<Task<Void, Never>?>(nil)
        await phone.signer.writeLines { [phone] kind, id, at, first in   // the entry on what is gone comes before the request
            front.withLock { task in if task == nil { task = Task { await phone.signer.certifyIfNeeded(records: [other.id]) } } }
            for _ in 0..<6_000 {   // a minute at most
                if await phone.keys.attestRequests.count > 1 { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return await phone.lines.write(kind, id, at, first)
        }
        let new = event(4), limit = removed(oldest)
        let turn = Task { await phone.signer.logWritten(generation: 1, events: [new, other], limitRemoved: limit) }
        try await waitUntil { !phone.waits.all.isEmpty }
        XCTAssertEqual(phone.waits.all, [true])
        await phone.keys.releaseHeldAttestation()
        await turn.value
        await front.withLock { $0 }?.value
        XCTAssertEqual(phone.waits.all, [true, false])
        let asked = await phone.keys.attestRequests.count
        XCTAssertEqual(asked, 2, "one for each phone")
    }

    /// Home says to open Malinois again, so that has to ask at once, not a minute after the last try: without a connection the same key
    /// goes to Apple again, as Apple asks for that error.
    func testComingToTheFrontAsksAtOnceWhereAKeyWaits() async throws {
        let waits = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain())
        await keys.failNextAttestations([DCError(.serverUnavailable)])
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", now: { [signedAt] in signedAt },
                                    retryAfter: 60, waitsForAKeyChanged: waits.handler, keyList: TestKeyList())
        await signer.certifyIfNeeded(records: [])
        XCTAssertEqual(waits.all, [true])
        await signer.certifyIfNeeded(records: [])
        let asked = await keys.attestRequests.map(\.key)
        XCTAssertEqual([asked.count, Set(asked).count], [2, 1])
        XCTAssertEqual(waits.all, [true, false])
    }

    /// Any other error of Apple's gives the key up, as Apple asks: the same one again could fail for ever. The next try makes another, a
    /// minute later at the earliest, so that opening Malinois again and again doesn't use up a key each time.
    func testAKeyThatAppleDoesNotCertifyIsGivenUp() async throws {
        for failure in [DCError.Code.unknownSystemFailure, .invalidKey, .invalidInput] {
            try makeFolders()
            let waits = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain()), later = Mutex<TimeInterval>(0)
            await keys.failNextAttestations([DCError(failure)])
            let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)",
                                        now: { [signedAt] in signedAt.addingTimeInterval(later.withLock { $0 }) },
                                        retryAfter: 60, waitsForAKeyChanged: waits.handler, keyList: TestKeyList())
            for seconds in [0, 59] {
                later.withLock { $0 = TimeInterval(seconds) }
                await signer.certifyIfNeeded(records: [])
            }
            let first = await keys.attestRequests.map(\.key)
            XCTAssertEqual(first.count, 1, "\(failure.rawValue)")
            XCTAssertEqual(try lostKeys().map { $0.base64EncodedString() }, first, "\(failure.rawValue)")
            XCTAssertEqual(waits.all, [true], "\(failure.rawValue)")
            later.withLock { $0 = 61 }
            await signer.certifyIfNeeded(records: [])
            let asked = await keys.attestRequests.map(\.key)
            XCTAssertEqual([asked.count, Set(asked).count], [2, 2], "\(failure.rawValue)")
            XCTAssertEqual(waits.all, [true, false], "\(failure.rawValue)")
        }
    }

    /// The same where the phone locks before Apple's answer, so the file can't note it: that key doesn't go to Apple again, and the
    /// minute is waited for too.
    func testAKeyThatAppleDoesNotCertifyIsGivenUpBehindTheLockToo() async throws {
        let waits = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain()), clock = Clock()
        let signer = signer(keys, waits, at: clock)
        await keys.failNextAttestations([DCError(.unknownSystemFailure)])
        await keys.holdNextAttestation()
        let start = Task { await signer.certifyIfNeeded(records: []) }
        try await waitUntil { await keys.attestRequests.count == 1 }
        try setFileWritable(false)
        await keys.releaseHeldAttestation()
        await start.value
        try setFileWritable(true)
        XCTAssertEqual(try lostKeys(), [], "a control: it couldn't be noted")
        clock.set(1)
        await signer.certifyIfNeeded(records: [])
        var asked = await keys.attestRequests.map(\.key)
        XCTAssertEqual(asked.count, 1)
        clock.set(61)
        await signer.certifyIfNeeded(records: [])
        asked = await keys.attestRequests.map(\.key)
        XCTAssertEqual([asked.count, Set(asked).count], [2, 2])
        XCTAssertEqual(waits.all, [true, false])
    }

    /// The iPhone's clock was a day ahead at the refusal and is put right: the minute is over, not a day away.
    func testAClockThatIsSetBackEndsTheMinute() async throws {
        let waits = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain()), clock = Clock(86_400)
        let signer = signer(keys, waits, at: clock)
        await keys.failNextAttestations([DCError(.unknownSystemFailure)])
        await signer.certifyIfNeeded(records: [])
        clock.set(0)
        await signer.certifyIfNeeded(records: [])
        let asked = await keys.attestRequests.map(\.key)
        XCTAssertEqual([asked.count, Set(asked).count], [2, 2])
        XCTAssertEqual(waits.all, [true, false])
    }

    /// A backup brought a key that waited for Apple on the old iPhone. It never goes to Apple here, and it is no reason to skip the minute
    /// where a new one can't be made or saved. Nor is it noted as one that Apple refused.
    func testAKeyThatWaitedOnAnotherIPhoneIsNoReasonToSkipTheMinute() async throws {
        for saving in [false, true] {
            try makeFolders()
            let chain = try TestAttestationChain(), old = FakeKeyService(chain: chain, attestFailures: [DCError(.serverUnavailable)])
            await signer(old, WaitsTold(), at: Clock()).certifyIfNeeded(records: [])
            let waits = WaitsTold(), keys = FakeKeyService(chain: chain), clock = Clock(), list = TestKeyList()
            let new = signer(keys, waits, at: clock, list)
            if saving { list.failNextWrites(1) } else { await keys.failNextKeys([DCError(.unknownSystemFailure)]) }
            for seconds in [0, 10] {
                clock.set(TimeInterval(seconds))
                await new.certifyIfNeeded(records: [])
            }
            var tried = await keys.keyRequests
            XCTAssertEqual(tried, 1, "\(saving)")
            XCTAssertEqual(try lostKeys(), [], "\(saving)")
            clock.set(61)
            await new.certifyIfNeeded(records: [])
            tried = await keys.keyRequests
            let asked = await keys.attestRequests.count
            XCTAssertEqual([tried, asked], [2, 1], "\(saving)")
            XCTAssertEqual(waits.all, [true, false], "\(saving)")
        }
    }

    /// Where App Attest has no key to give on this iPhone, nothing that Home could advise would help: it is told nothing, and what
    /// it was told before is taken back.
    func testHomeIsToldNothingWhereThisIPhoneCannotSign() async throws {
        let waits = WaitsTold(), chain = try TestAttestationChain()
        func signer(_ keys: FakeKeyService) -> EvidenceSigner {
            EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0, waitsForAKeyChanged: waits.handler,
                           keyList: TestKeyList())
        }
        let unsupported = signer(FakeKeyService(supported: false, chain: chain))
        await unsupported.certifyIfNeeded(records: nil)
        await unsupported.logWritten(generation: 1, events: [event(1)])
        XCTAssertEqual(waits.all, [])
        try makeFolders()
        let keys = FakeKeyService(chain: chain, attestFailures: [DCError(.serverUnavailable), DCError(.featureUnsupported)])
        let second = signer(keys)
        for _ in 1...2 { await second.certifyIfNeeded(records: []) }
        await second.logWritten(generation: 1, events: [event(1)])
        XCTAssertEqual(waits.all, [true, false], "nor at an entry that nothing can sign")
        XCTAssertEqual(try lostKeys(), [], "and the key isn't given up")
    }

    /// Behind the lock the signature file can't be written, which is no fault, and Home is told nothing of it. On an unlocked phone it is one. (With the change.)
    func testBehindTheLockAFileThatCannotBeWrittenIsNoFault() async throws {
        let chain = try TestAttestationChain()
        for isUnlocked in [false, true] {
            try makeFolders()
            let told = WaitsTold()
            let signer = EvidenceSigner(file: file, keys: FakeKeyService(chain: chain), mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                        cannotSignChanged: told.handler, isUnlocked: { isUnlocked }, keyList: TestKeyList())
            await signer.certifyIfNeeded(records: [])
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.url.path)
            await signer.logWritten(generation: 1, events: [event(1)])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
            XCTAssertEqual(told.all, isUnlocked ? [true] : [], "unlocked: \(isUnlocked)")
        }
    }

    /// The same of the line of the first key. Behind the lock it is no fault, and after the unlock an entry that comes while there is no key yet tries nothing with the
    /// file, so nothing is told of it then either. On an unlocked phone it is told, and stands. Red: it was told in neither case.
    func testAKeyThatCouldNotBeSavedBehindTheLockIsNoFault() async throws {
        let chain = try TestAttestationChain()
        for isLocked in [true, false] {
            try makeFolders()
            try Data().write(to: file.url)
            try setFileWritable(false)
            let told = WaitsTold(), lock = Clock(isLocked ? 1 : 0)   // any other time than 0: locked
            let signer = EvidenceSigner(file: file, keys: FakeKeyService(chain: chain), mediaDirectory: media, app: "1.18 (100)", retryAfter: 60,
                                        cannotSignChanged: told.handler, isUnlocked: { lock.seconds == 0 }, keyList: TestKeyList())
            await signer.certifyIfNeeded(records: [])
            lock.set(0)
            try setFileWritable(true)
            await signer.logWritten(generation: 1, events: [event(1)])
            XCTAssertEqual(told.all, isLocked ? [] : [true], "locked: \(isLocked)")
        }
    }

    /// The file can't take an event's signature, and the event has left the log by the next write: there is nothing to sign then, and the file takes nothing still. That is
    /// told until it takes a line. Red: a write with nothing to sign took it back.
    func testOnlyALineThatTheFileTakesShowsThatItTakesThem() async throws {
        try makeFolders()
        let told = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain())
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                    cannotSignChanged: told.handler, isUnlocked: { true }, keyList: TestKeyList())
        await signer.certifyIfNeeded(records: [])
        await keys.holdNextAssertion()
        let signing = Task { await signer.logWritten(generation: 1, events: [event(1)]) }
        try await waitUntil { await keys.assertionRequests == 1 }
        try setFileWritable(false)
        await keys.releaseHeldAssertion()
        await signing.value
        XCTAssertEqual(told.all, [true], "a control")
        await signer.logWritten(generation: 2, events: [])
        XCTAssertEqual(told.all, [true], "nothing to sign, and no room still")
        try setFileWritable(true)
        await signer.logWritten(generation: 3, events: [])
        XCTAssertEqual(told.all, [true, false], "room again")
    }

    /// The file can't be read at first, and by the next write of the log it can. There is nothing to sign and nothing to write then, and what was told is taken back all
    /// the same. (With the change.)
    func testAFileThatCanBeReadAgainIsNoFaultAnyMore() async throws {
        try makeFolders()
        try Data().write(to: file.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.url.path)
        let told = WaitsTold()
        let signer = EvidenceSigner(file: file, keys: FakeKeyService(chain: try TestAttestationChain()), mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                    cannotSignChanged: told.handler, isUnlocked: { true }, keyList: TestKeyList())
        await signer.logWritten(generation: 1, events: [event(1)])
        XCTAssertEqual(told.all, [true], "a control")
        try setFileWritable(true)
        await signer.logWritten(generation: 2, events: [])
        XCTAssertEqual(told.all, [true, false])
    }

    /// A start that can't read the signature file, or the Keychain's list of keys, says so before any entry comes, as does each later start. A return to the front that can
    /// read both takes it back. Behind the lock neither can be read, which is no fault. Red: nothing was told before the next entry (gemini-118-2).
    func testAStartThatCannotReadTheFileOrTheListSaysSoAtOnce() async throws {
        let chain = try TestAttestationChain()
        for (isUnlocked, listFails) in [(true, false), (true, true), (false, false)] {
            try makeFolders()
            try Data().write(to: file.url)
            let told = WaitsTold(), list = TestKeyList()
            if listFails { list.failNextReads(1) } else { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.url.path) }
            let signer = EvidenceSigner(file: file, keys: FakeKeyService(chain: chain), mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                        cannotSignChanged: told.handler, isUnlocked: { isUnlocked }, keyList: list)
            await signer.certifyIfNeeded(records: [])
            XCTAssertEqual(told.all, isUnlocked ? [true] : [], "unlocked: \(isUnlocked), the list fails: \(listFails)")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
            await signer.certifyIfNeeded(records: [])
            XCTAssertEqual(told.all, isUnlocked ? [true, false] : [], "read again, unlocked: \(isUnlocked), the list fails: \(listFails)")
        }
    }

    /// The same in the other direction, with nothing that waits in memory: the file refuses an event's line before App Attest has signed it. It is writable again by the
    /// next write, which holds nothing to sign, and that proves nothing: what was told stands until the file has taken a line. A guard.
    func testAFileThatCouldTakeALineAgainHasNotTakenOne() async throws {
        try makeFolders()
        let told = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain())
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                    cannotSignChanged: told.handler, isUnlocked: { true }, keyList: TestKeyList())
        await signer.certifyIfNeeded(records: [])
        try setFileWritable(false)
        await signer.logWritten(generation: 1, events: [event(1)])
        let asked = await keys.assertionRequests
        XCTAssertEqual(asked, 0, "refused before the signature - a control")
        XCTAssertEqual(told.all, [true], "a control")
        try setFileWritable(true)
        await signer.logWritten(generation: 2, events: [])
        XCTAssertEqual(told.all, [true], "nothing was written")
        await signer.logWritten(generation: 3, events: [event(2)])
        XCTAssertEqual(told.all, [true, false], "a line was")
    }

    /// Two events are written at once, and the signature file refuses the first one's line, before App Attest has signed it or after. While it refuses, a return to the front
    /// asks for no signature. Once it takes lines again, a return or a share of the first event has both signed, though nothing more is recorded. Red: the second one stayed
    /// unsigned, and Home said nothing of it.
    func testWhatWasLeftBehindARefusedLineIsSignedOnceTheFileTakesLines() async throws {
        for (isSignedFirst, isAShare) in [(false, false), (true, false), (true, true)] {
            let what = "signed first: \(isSignedFirst), a share: \(isAShare)"
            try makeFolders()
            let told = WaitsTold(), keys = FakeKeyService(chain: try TestAttestationChain()), both = [event(2), event(1)]
            let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", retryAfter: 0,
                                        cannotSignChanged: told.handler, isUnlocked: { true }, keyList: TestKeyList())
            await signer.certifyIfNeeded(records: [])
            if isSignedFirst {
                await keys.holdNextAssertion()
                let signing = Task { await signer.logWritten(generation: 1, events: both) }
                try await waitUntil { await keys.assertionRequests == 1 }
                try setFileWritable(false)
                await keys.releaseHeldAssertion()
                await signing.value
            } else {
                try setFileWritable(false)
                await signer.logWritten(generation: 1, events: both)
            }
            XCTAssertEqual(told.all, [true], "\(what): a control")
            let asked = await keys.assertionRequests
            for _ in 1...3 { await signer.certifyIfNeeded(records: []) }
            let askedSince = await keys.assertionRequests
            XCTAssertEqual(askedSince, asked, "\(what): nothing is asked for while it refuses")
            XCTAssertEqual(told.all, [true], what)
            try setFileWritable(true)
            if isAShare {
                let first = await signer.exportReadiness(both[0].id)
                XCTAssertEqual(first, .ready, what)
            } else {
                await signer.certifyIfNeeded(records: [])
            }
            let signed = try XCTUnwrap(file.read()).filter { $0.kind == .signature }.compactMap(\.record)
            XCTAssertEqual(signed, both.map(\.id), what)
            let second = await signer.exportReadiness(both[1].id)
            XCTAssertEqual(second, .ready, what)
            XCTAssertEqual(told.all, [true, false], what)
        }
    }

    // MARK: - A signature that waits to be saved

    /// App Attest signs an event for the first time, and the file can't take the line (a full disk). The line waits in memory.
    /// If the log's limit removes the event meanwhile, the store must not forget that it did: the signature is saved later,
    /// and without the removal the event would be reported as taken out of the log. Another event that the limit removes at the same
    /// time, and that was never signed, waits for nothing: the store may forget it at once.
    func testARemovalIsRememberedWhileTheEventsFirstSignatureWaitsToBeSaved() async throws {
        let other = event(1), removedOne = event(2), next = event(3), neverSigned = event(4)
        let phone = try await move(holding: [other], losingTheKey: false)
        let asked = await phone.keys.assertionRequests
        await phone.keys.holdNextAssertion()
        let signing = Task { await phone.signer.logWritten(generation: 1, events: [removedOne, other]) }
        try await waitUntil { await phone.keys.assertionRequests > asked }
        try setFileWritable(false)
        await phone.keys.releaseHeldAssertion()
        await signing.value
        await phone.signer.logWritten(generation: 2, events: [next, other],
                                      limitRemoved: removed(removedOne).merging(removed(neverSigned)) { $1 })
        XCTAssertEqual(phone.accounted.all, [neverSigned.id], "not forgotten while its signature waits, and it alone")
        try setFileWritable(true)
        // As the store does it: the removal comes with every write until the signer has accounted for it.
        await phone.signer.logWritten(generation: 3, events: [next, other],
                                      limitRemoved: phone.accounted.all.contains(removedOne.id) ? [:] : removed(removedOne))
        XCTAssertEqual(try signed(phone).compactMap(absence), [], "never reported as taken out")
        XCTAssertEqual(try signed(phone).compactMap(retired), [[EvidenceForm.Retired(keyID: phone.first, counters: [2...2])]])
        XCTAssertEqual(phone.lines.ids, [])
        XCTAssertEqual(phone.accounted.all, [neverSigned.id, removedOne.id])
    }

    // MARK: - Helpers

    private func setFileWritable(_ writable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: writable ? 0o644 : 0o444], ofItemAtPath: file.url.path)
    }

    /// A start of Malinois with the app's own minute between two tries, by `clock`.
    private func signer(_ keys: FakeKeyService, _ waits: WaitsTold, at clock: Clock, _ list: TestKeyList = TestKeyList()) -> EvidenceSigner {
        EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.18 (100)", now: { [signedAt] in signedAt.addingTimeInterval(clock.seconds) },
                       retryAfter: 60, waitsForAKeyChanged: waits.handler, keyList: list)
    }

    /// The iPhone's clock, so many seconds after `signedAt`.
    private final class Clock: Sendable {
        private let time: Mutex<TimeInterval>
        init(_ seconds: TimeInterval = 0) { time = Mutex(seconds) }
        var seconds: TimeInterval { time.withLock { $0 } }
        func set(_ seconds: TimeInterval) { time.withLock { $0 = seconds } }
    }

    /// What Share makes its ZIP from.
    private func exporter(_ phone: Phone) -> EvidenceExporter { exporter(phone.signer) }
    private func exporter(_ signer: EvidenceSigner) -> EvidenceExporter {
        EvidenceExporter(signer: signer, mediaDirectory: media, temporaryDirectory: out)
    }

    /// The keys that the file says App Attest has lost, in its order.
    private func lostKeys() throws -> [Data] { try XCTUnwrap(file.read()).filter { $0.kind == .keyLost }.compactMap(\.key) }

    /// The app's next launch on the new iPhone: the same files, the same keys, the same list in the Keychain.
    private func launchAgain(_ phone: Phone, holding events: [Event]) async -> EvidenceSigner {
        let signer = phone.makeSigner(file, media, signedAt)
        await signer.writeLines(with: phone.write)
        await signer.heardTheLogRead(Set(events.map(\.id)))
        await signer.certifyIfNeeded(records: events.map(\.id))
        return signer
    }

    private func check(_ bundle: URL, _ phone: Phone) throws -> EvidenceBundle.Report {
        try EvidenceBundle.check(bundle, appID: TestApp.id, roots: [phone.chain.rootDER])
    }

    /// Waits until `condition` holds, for a minute at most.
    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<6_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("waited a minute")
    }

    /// The new iPhone, its signer started on the files that the backup brought.
    private final class Phone: Sendable {
        let signer: EvidenceSigner
        let keys: FakeKeyService
        let chain: TestAttestationChain
        /// The old iPhone's key.
        let first: Data
        let accounted: AccountedRemovals
        /// The lines that the store was told to hold from the log's limit.
        let held: LinesHeld
        /// What Home was told, by every launch of this iPhone's.
        let waits: WaitsTold
        /// The Keychain's list of the keys that Malinois made on this iPhone.
        let list: TestKeyList
        let lines = LineWriter()
        /// A launch of Malinois on this iPhone.
        let makeSigner: @Sendable (EvidenceSignatureFile, URL, Date) -> EvidenceSigner
        private let asked = Mutex<[Int]>([])
        /// For each line handed to the event log: how many certifications Apple had been asked for by then.
        var askedBeforeEachLine: [Int] { asked.withLock { $0 } }
        /// The event log's side: it takes each line, and notes how often Apple had been asked.
        var write: @Sendable (StatusKind, UUID, Date, Bool) async -> Bool {
            { [self] kind, id, at, first in
                let count = await keys.attestRequests.count
                asked.withLock { $0.append(count) }
                return await lines.write(kind, id, at, first)
            }
        }

        init(file: EvidenceSignatureFile, media: URL, keys: FakeKeyService, chain: TestAttestationChain, first: Data, now: Date) {
            self.keys = keys
            self.chain = chain
            self.first = first
            let accounted = AccountedRemovals(), list = TestKeyList(), waits = WaitsTold(), held = LinesHeld()
            self.accounted = accounted
            self.held = held
            self.waits = waits
            self.list = list
            makeSigner = { file, media, now in
                EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.10 (81)", now: { now }, retryAfter: 0,
                               removalsAccounted: accounted.handler, linesOwedChanged: held.handler, waitsForAKeyChanged: waits.handler,
                               keyList: list)
            }
            signer = makeSigner(file, media, now)
        }
    }

    /// The lines owed their note, as the signer tells the store.
    private final class LinesHeld: Sendable {
        private let told = Mutex<[Set<UUID>]>([])
        var last: Set<UUID>? { told.withLock { $0.last } }
        var handler: @Sendable (Set<UUID>) -> Void { { [self] ids in told.withLock { $0.append(ids) } } }
    }

    /// Whether new events wait for a key, as the signer tells it.
    private final class WaitsTold: Sendable {
        private let told = Mutex<[(waits: Bool, number: Int)]>([])
        var all: [Bool] { told.withLock { $0.map(\.waits) } }
        var numbers: [Int] { told.withLock { $0.map(\.number) } }
        var handler: @Sendable (Bool, Int) -> Void { { [self] waits, number in told.withLock { $0.append((waits, number)) } } }
    }

    /// A move to a new iPhone: on the old one, `events` are signed (the first in the list first), then `onTheOldPhone` runs.
    /// The new one has the files, App Attest has none of the old one's keys (unless not `losingTheKey`) and answers `loss` for
    /// them, and the Keychain's list is empty. Malinois has started there: nothing shows the loss yet, so Apple has been asked for the old key alone.
    private func move(holding events: [Event], losingTheKey: Bool = true, answering loss: FakeKeyService.Loss = .invalidInputUntilAnotherKeyIsMade,
                      onTheOldPhone: @MainActor (EvidenceSigner, FakeKeyService) async throws -> Void = { _, _ in }) async throws -> Phone {
        let chain = try TestAttestationChain()
        let keys = FakeKeyService(chain: chain)
        let old = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.10 (81)", now: { [signedAt] in signedAt },
                                 retryAfter: 0, keyList: TestKeyList())
        await old.certifyIfNeeded(records: [])
        await old.logWritten(generation: 1, events: events)
        try await onTheOldPhone(old, keys)
        let first = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key)
        if losingTheKey { await keys.lose(first.base64EncodedString(), answering: loss) }
        let phone = Phone(file: file, media: media, keys: keys, chain: chain, first: first, now: signedAt)
        await phone.signer.writeLines(with: phone.write)
        await phone.signer.heardTheLogRead(Set(events.map(\.id)))
        await phone.signer.certifyIfNeeded(records: events.map(\.id))
        let asked = await keys.attestRequests.count
        XCTAssertEqual(asked, 1, "the start alone shows no loss")
        return phone
    }

    private func event(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 10, 31, 1, minute)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
    }

    /// A status entry of this phone's, `minute` minutes into the hour.
    private func entry(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 10, 31, 1, 0).addingTimeInterval(TimeInterval(minute * 60))
        return Event(startDate: start, endDate: start, triggeredSensors: [], cloudSyncState: .pending, stateChange: "settingsReset")
    }

    /// What the log's limit removed, as the store tells the signer.
    private func removed(_ event: Event) -> [UUID: RecordIdentity] { [event.id: event.evidenceIdentity] }

    /// Every key that the file certifies, checked with the verifier's rules.
    private func certified(_ phone: Phone) throws -> [EvidenceCertifiedKey] {
        let entries = try XCTUnwrap(file.read())
        return try entries.filter { $0.kind == .keyCertified }.map { line in
            let made = try XCTUnwrap(entries.last { $0.kind == .keyPending && $0.key == line.key })
            return try EvidenceVerifier.certify(attestation: try XCTUnwrap(line.attestation), statement: try XCTUnwrap(made.statement),
                                                appID: TestApp.id, roots: [phone.chain.rootDER])
        }
    }

    /// The new iPhone's key: the second of two.
    private func secondKey(_ phone: Phone, line: UInt = #line) throws -> EvidenceCertifiedKey {
        let keys = try certified(phone)
        XCTAssertEqual(keys.count, 2, "one key of each iPhone's", line: line)
        return try XCTUnwrap(keys.last { $0.keyID != phone.first }, "no new key", line: line)
    }

    /// Every signature in the file, in its order, checked with the verifier's rules under the key that it names.
    private func signed(_ phone: Phone) throws -> [EvidenceSignedEntry] {
        let keys = try certified(phone)
        return try XCTUnwrap(file.read()).filter { $0.kind == .signature }.map { line in
            let key = try XCTUnwrap(keys.first { $0.keyID == line.key }), statement = try XCTUnwrap(line.statement)
            return try EvidenceVerifier.check(assertion: try XCTUnwrap(line.assertion), formHash: TestApp.sha256(statement),
                                              form: statement, under: key)
        }
    }

    /// The event that a signature signs; nil for a statement of another kind.
    private func record(_ entry: EvidenceSignedEntry) -> UUID? {
        if case .record(let form)? = entry.statement { form.id } else { nil }
    }

    /// The lines on events that are gone, given to the event log.
    private func linesOnWhatIsGone(_ phone: Phone) -> Int { phone.lines.written.filter { Event.signedRecordsGone(kind: $0) != nil }.count }

    /// The events that a signature says are gone.
    private func absence(_ entry: EvidenceSignedEntry) -> [UUID]? {
        if case .absence(let absence)? = entry.statement { absence.records.map(\.id) } else { nil }
    }

    /// The signatures that a statement says the log's limit took.
    private func retired(_ entry: EvidenceSignedEntry) -> [EvidenceForm.Retired]? {
        if case .retention(let retention)? = entry.statement { retention.retired } else { nil }
    }

    /// Runs the main run loop until `condition` holds, for a minute of awake time at most.
    private func pump(until condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 60
        while !condition(), ProcessInfo.processInfo.systemUptime < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }
}
