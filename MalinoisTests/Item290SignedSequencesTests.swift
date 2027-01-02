//
//  Item290SignedSequencesTests.swift
//  MalinoisTests
//
//  BACKLOG 290, row 73 of 1.18's list (item 249's B10, first asked for by a review of 1.13): sequences of what happens to a phone's log and
//  its signatures, drawn at random and checked by the rules of the Mac verifier. The faults it looks for live only in particular
//  sequences: item 242's A1 and A2 and glm-5.3-2 each needed three or four things in one order, and each was found by reading.
//  The log and its limit, the signer and Share's bundle are the app's own; App Attest is played by the tests' stand-in, since it doesn't run
//  in the Simulator. A run of Malinois ends without warning, also in the middle of a signature, and the next one finds the files as they
//  lay. Each sequence has a number: the same number draws the same sequence again.
//

import DeviceCheck
import XCTest
@testable import Malinois

@MainActor
final class Item290SignedSequencesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Sequences")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Whatever came before it, the ZIP of an event has all that the verifier asks for: every key certified, every signature good, no
    /// counter and no revision missing, nothing said to be gone, and the photo as it was signed. So nobody who is sent an honest ZIP reads of
    /// a problem.
    func testAnHonestLogsZIPsCheckOutAfterAnySequence() async throws {
        var bundles = 0, steps: [Step: Int] = [:]
        for number in UInt64(1)...8 {
            let phone = try await Phone(number)
            for _ in 0..<24 where !phone.hasFailed {
                let step = try await phone.doSomething()
                steps[step, default: 0] += 1
            }
            for _ in 0..<3 where !phone.hasFailed { try await phone.share() }
            guard !phone.hasFailed else { return phone.run.keys.stop() }   // said once: what follows from it would take minutes, and say no more
            bundles += phone.bundles
            XCTAssertEqual(phone.linesOfSignaturesGone, [], "sequence \(number): nothing left the log but by its limit, after \(phone.steps)")
            phone.run.keys.stop()
        }
        XCTAssertGreaterThan(bundles, 40, "a control: the ZIPs that were checked")
        for step in Step.allCases { XCTAssertGreaterThan(steps[step] ?? 0, 3, "a control: \(step)") }
    }

    // MARK: - What can happen

    private enum Step: CaseIterable {
        /// Somebody touches the phone: an event, with a photo or without.
        case event
        /// The photo of an earlier event comes late.
        case latePhoto
        /// The owner says of an earlier event that it was them.
        case itWasMe
        /// Armed, or disarmed.
        case armOrDisarm
        /// So many status entries that the limit takes the oldest.
        case manyEntries
        /// So many within the time of one save that the limit takes some of these too, before the signer has heard of any.
        case aBurst
        /// App Attest refuses the next signature.
        case aSignatureFails
        /// Malinois ends, and starts again.
        case stop
        /// The same in the middle of a signature: App Attest has made it, or refused it, and Malinois never hears.
        case stopInASignature
        /// The phone is restarted by force, and App Attest's count goes back.
        case forcedRestart
        /// App Attest has lost the key, as after a restore.
        case keyLost
        /// An event is shared, and its ZIP checked.
        case share
    }

    // MARK: - The phone

    /// One phone through one sequence.
    @MainActor
    private final class Phone {
        private let number: UInt64
        private var random: SeededGenerator
        private let appAttest: FakeKeyService
        private let chain: TestAttestationChain
        private let out: URL
        private(set) var run: Run
        private var time = Date().addingTimeInterval(-86_400)
        private var session: String?
        private(set) var bundles = 0
        /// What was done, in order, for the message of a failure.
        private(set) var steps: [String] = []
        private(set) var linesOfSignaturesGone: [String] = []
        /// Something was not as it has to be, and has been said.
        private(set) var hasFailed = false
        /// By key: the counters of signatures that App Attest made and Malinois never got.
        private var neverGot: [Data: Set<UInt32>] = [:]
        private var keysLost: Set<Data> = []

        init(_ number: UInt64) async throws {
            self.number = number
            random = SeededGenerator(seed: 0x0290_0073_0000 &+ number)
            chain = try TestAttestationChain()
            appAttest = FakeKeyService(chain: chain)
            EvidenceSigning.keyListForTesting = TestKeyList()   // this phone's own
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item290Sequences-\(UUID().uuidString)")
            out = folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            run = try Run(in: try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("\(number)-0"), appAttest)
            heed(run)
            let run = run
            let certified = await Item265Rig.waitUntil(timeout: 30) { run.file.read()?.contains { $0.kind == .keyCertified } == true }
            XCTAssertTrue(certified, "sequence \(number): Apple certifies the first key - a control")
        }

        /// The signer's lines go into the log, as the engine writes them. One that says that signed records are gone, or that their signatures
        /// are missing, has no place in any of these sequences.
        private func heed(_ run: Run) {
            run.signing.writeLines { [weak self, weak run] kind, id, at, _ in
                if kind.text.hasPrefix("signedRecordsGone") || kind.text == "signaturesMissing" { self?.linesOfSignaturesGone.append(kind.text) }
                run?.store.add(Event(id: id, startDate: at, endDate: at, triggeredSensors: [], stateChange: kind.text), placedByItsTime: true)
                return true
            }
        }

        // MARK: The steps

        func doSomething() async throws -> Step {
            let step = draw()
            steps.append("\(step)")
            switch step {
            case .event: add(photo: Bool.random(using: &random))
            case .latePhoto:
                if var event = run.store.events.filter({ isAnIncident($0) && $0.mediaFilename == nil }).randomElement(using: &random) {
                    event.mediaFilename = try photo()
                    run.store.update(event)
                }
            case .itWasMe:
                if var event = run.store.events.filter({ isAnIncident($0) && $0.ownerAttributed != true }).randomElement(using: &random) {
                    event.ownerAttributed = true
                    run.store.update(event)
                }
            case .armOrDisarm: armOrDisarm()
            case .manyEntries:
                for _ in 0..<60 { add("settingsReset") }
            case .aBurst:
                for _ in 0..<EventStore.maxAuditEvents + 10 { add("settingsReset") }
            case .aSignatureFails: await appAttest.failNextAssertions([DCError(.serverUnavailable)])
            case .stop: try await startAgain()
            case .stopInASignature: try await stopInASignature()
            case .forcedRestart:
                try await startAgain()
                if let key = currentKey { await appAttest.rollBackCount(of: key.base64EncodedString(), by: UInt32.random(in: 1...3, using: &random)) }
            case .keyLost:
                if let key = currentKey {
                    await appAttest.lose(key.base64EncodedString())
                    keysLost.insert(key)
                }
            case .share: try await share()
            }
            // Half of the time the next step finds the signer at work.
            if Bool.random(using: &random) { try await Task.sleep(for: .milliseconds(Int.random(in: 1...40, using: &random))) }
            return step
        }

        private func draw() -> Step {
            let weights: [(Step, Int)] = [(.event, 20), (.latePhoto, 8), (.itWasMe, 8), (.armOrDisarm, 10), (.manyEntries, 6), (.aBurst, 4), (.aSignatureFails, 6),
                                          (.stop, 9), (.stopInASignature, 9), (.forcedRestart, 5), (.keyLost, 4), (.share, 15)]
            var left = Int.random(in: 0..<weights.reduce(0) { $0 + $1.1 }, using: &random)
            for (step, weight) in weights {
                if left < weight { return step }
                left -= weight
            }
            return .event
        }

        private func add(photo hasPhoto: Bool) {
            time += 60
            var event = Event(startDate: time, endDate: time.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
            event.armedSession = session ?? Event.noArmedSession
            if hasPhoto { event.mediaFilename = try? photo() }
            run.store.add(event)
        }

        private func add(_ kind: String, id: UUID = UUID()) {
            time += 60
            var entry = Event(id: id, startDate: time, endDate: time, triggeredSensors: [], stateChange: kind)
            entry.armedSession = session ?? Event.noArmedSession
            run.store.add(entry)
        }

        private func armOrDisarm() {
            if session == nil {
                let id = UUID()
                session = id.uuidString
                add("armed", id: id)
            } else {
                add("disarmed")
                session = nil
            }
        }

        private func photo() throws -> String {
            let name = "\(UUID().uuidString).jpg"
            try FileManager.default.createDirectory(at: run.store.mediaDirectory, withIntermediateDirectories: true)
            try Data((0..<200).map { _ in UInt8.random(in: 0...255, using: &random) }).write(to: run.store.mediaDirectory.appendingPathComponent(name))
            return name
        }

        private func isAnIncident(_ event: Event) -> Bool { !event.isMirrored && !event.isStateChange }

        /// The key that the file names last as certified and not lost.
        private var currentKey: Data? { run.file.read()?.last { $0.kind == .keyCertified && !keysLost.contains($0.key ?? Data()) }?.key }

        // MARK: The end of a run

        /// Malinois ends here, whatever it was doing, and the next run finds the files as they lie.
        private func startAgain() async throws {
            run.keys.stop()
            try await Task.sleep(for: .milliseconds(30))   // what the signer had in hand has come back to it, refused
            for (key, counters) in run.keys.neverGot { neverGot[key, default: []].formUnion(counters) }
            run.store.drainIOForTesting()
            let next = run.root.deletingLastPathComponent().appendingPathComponent("\(number)-\(steps.count)")
            try FileManager.default.copyItem(at: run.root, to: next)   // a copy: the run that has ended can't touch the next one's
            run = try Run(in: next, appAttest)
            heed(run)
        }

        private func stopInASignature() async throws {
            run.keys.stopInTheNextSignature()
            add(photo: Bool.random(using: &random))
            let run = run
            // With no key in use nothing is signed: an earlier stop came while Apple certified a new one, and the next try is due as Malinois comes
            // to the screen. Then this is a stop like any other.
            let stopped = await Item265Rig.waitUntil(timeout: 30) {
                run.keys.isOver || run.file.read()?.last { [.keyPending, .keyCertified, .keyLost].contains($0.kind) }?.kind != .keyCertified
            }
            expect(stopped, "stopped in a signature - a control")
            try await startAgain()
        }

        // MARK: Share

        /// Shares one of the log's own records, and checks its ZIP's folder as the Mac verifier does.
        func share() async throws {
            guard let drawn = run.store.events.filter({ !$0.isMirrored }).randomElement(using: &random) else { return }
            let exporter = EvidenceExporter(signer: run.signing.signer, mediaDirectory: run.store.mediaDirectory, temporaryDirectory: out)
            var deadline = ContinuousClock.now
            var made: URL?, tries = 0
            repeat {
                let log = run.store.events
                guard let record = log.first(where: { $0.id == drawn.id }) else { return }   // the limit has taken it meanwhile
                made = try await exporter.folder(of: record, log: log, in: out)
                if made != nil { break }
                tries += 1
                if tries == 1 {   // after a burst a hundred saves and more are still to come, and what was shared may stand in the last
                    run.store.drainIOForTesting()
                    deadline = .now.advanced(by: .seconds(20))
                }
                if tries.isMultiple(of: 20) { add("settingsReset") }   // a signature that failed is tried again at the log's next write
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            guard let made else {
                // Recorded while no key was certified, a record is never signed, and Share says so. That takes a key that was lost.
                let isSigned = run.file.read()?.contains { $0.kind == .signature && $0.record == drawn.id } == true
                return expect(!keysLost.isEmpty && !isSigned, "no ZIP of \(drawn.stateChange ?? "an event")")
            }
            defer { try? FileManager.default.removeItem(at: made) }
            let report = try EvidenceBundle.check(made, appID: TestApp.id, roots: [chain.rootDER])
            let found = problems(in: report)
            expect(found.isEmpty, "\(found)")
            expect(report.record == drawn.id, "the event that was shared - a control")
            expect(report.revisions.last?.facts == run.store.events.first { $0.id == drawn.id }?.evidenceFacts, "the event as the log has it")
            bundles += 1
        }

        private func expect(_ holds: Bool, _ what: String, line: UInt = #line) {
            guard !holds else { return }
            hasFailed = true
            XCTFail("sequence \(number): \(what), after \(steps)", line: line)
        }

        /// All that takes the verifier's PASS away. A counter is missing for good, and the verifier says so, where a signature was made and
        /// never got, and the key was lost before Malinois could name it: a stated limit (`EvidenceSequence.missing`).
        private func problems(in report: EvidenceBundle.Report) -> [String] {
            var found = report.keys.compactMap { $0.problem.map { "a key: \($0)" } } + report.signatures.compactMap { $0.problem.map { "a signature: \($0)" } }
            found += report.problems.map { "the ZIP: \($0)" } + report.unlisted.map { "not part of it: \($0)" }
            for sequence in report.sequences {
                let stated = keysLost.contains(sequence.keyID) ? neverGot[sequence.keyID] ?? [] : []
                let missing = sequence.missing.flatMap { Array($0) }.filter { !stated.contains($0) }
                if !missing.isEmpty { found.append("counters missing: \(missing)") }
            }
            if report.export == nil { found.append("no export statement") }
            if !report.afterExport.isEmpty { found.append("counters after the export: \(report.afterExport)") }
            if !report.unshown.isEmpty { found.append("statements it names and doesn't show") }
            if !report.unnamed.isEmpty { found.append("statements it shows and doesn't name") }
            if !report.unrelatedKeys.isEmpty { found.append("a key that isn't in the chain") }
            if report.missingRevisionCount > 0 { found.append("revisions missing: \(report.missingRevisions)") }
            if !report.revisionsInOrder || !report.recordsOutOfOrder.isEmpty { found.append("revisions not in order") }
            if !report.absences.isEmpty { found.append("records said to be gone") }
            found += report.attachments.filter { $0.outcome != .matches }.map { "\($0.name): \($0.outcome)" }
            return found
        }
    }

    // MARK: - One run of Malinois

    /// The app's log and signing, from its start to its end.
    @MainActor
    private final class Run {
        let root: URL
        let store: EventStore
        let keys: KeysOfARun
        let signing: EvidenceSigning
        var file: EvidenceSignatureFile { EvidenceSignatureFile(url: store.evidenceSignaturesURL) }

        init(in root: URL, _ appAttest: FakeKeyService) throws {
            self.root = root
            let before = EventStore.rootOverrideForTesting
            EventStore.rootOverrideForTesting = root
            defer { EventStore.rootOverrideForTesting = before }
            store = EventStore()
            keys = KeysOfARun(appAttest)
            signing = EvidenceSigning(store: store, keys: keys, center: NotificationCenter(), retryAfter: 0)
        }
    }

    /// App Attest as one run of Malinois reaches it. Once the run is over nothing of it gets through any more.
    private final class KeysOfARun: EvidenceKeyService, @unchecked Sendable {
        let isSupported = true
        private let appAttest: FakeKeyService
        private let lock = NSLock()
        private var over = false
        private var stopsInTheNext = false
        private var lost: [Data: Set<UInt32>] = [:]

        init(_ appAttest: FakeKeyService) { self.appAttest = appAttest }

        var isOver: Bool { lock.withLock { over } }
        /// By key: the counters of the signatures that were made and came back after the end.
        var neverGot: [Data: Set<UInt32>] { lock.withLock { lost } }
        func stop() { lock.withLock { over = true } }
        func stopInTheNextSignature() { lock.withLock { stopsInTheNext = true } }

        func generateKey() async throws -> String { try await through { try await self.appAttest.generateKey() } }

        func attestKey(_ keyID: String, clientDataHash: Data) async throws -> Data {
            try await through { try await self.appAttest.attestKey(keyID, clientDataHash: clientDataHash) }
        }

        func generateAssertion(_ keyID: String, clientDataHash: Data) async throws -> Data {
            guard !isOver else { throw DCError(.serverUnavailable) }
            var made: Data?, refusal: (any Error)?
            do { made = try await appAttest.generateAssertion(keyID, clientDataHash: clientDataHash) } catch { refusal = error }
            let comesTooLate = lock.withLock {
                if stopsInTheNext { over = true }   // refused or made: the run ends before it hears
                return over
            }
            if comesTooLate {
                if let key = Data(base64Encoded: keyID), let counter = made.flatMap(Self.counter) { lock.withLock { _ = lost[key, default: []].insert(counter) } }
                throw DCError(.serverUnavailable)
            }
            guard let made else { throw refusal ?? DCError(.serverUnavailable) }
            return made
        }

        private func through<Answer>(_ ask: () async throws -> Answer) async throws -> Answer {
            guard !isOver else { throw DCError(.serverUnavailable) }
            let answer = try await ask()
            guard !isOver else { throw DCError(.serverUnavailable) }
            return answer
        }

        /// The counter that an assertion carries: four bytes after the app's hash and the flags.
        private static func counter(of assertion: Data) -> UInt32? {
            guard let data = (try? EvidenceCBOR.decode(assertion))?["authenticatorData"]?.bytesValue, data.count >= 37 else { return nil }
            return Array(data)[33..<37].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
    }
}
