//
//  Item290JoinedAtOnceTests.swift
//  MalinoisTests
//
//  What comes while an event's photo or clip is being taken. A wrong PIN is an event of its own in that instant, and another tripwire's name is on the event and on
//  its way at once: until 1.18 both were in memory alone until the photo or clip ended, and lost if Malinois was stopped before (ADR 0126, ADR 0014). And the owner's
//  other devices take such a name (ADR 0006, ADR 0127), at the revision that their copy may have already: they refused it, and where no photo followed it never
//  arrived. Written before the changes, red at those commits unless marked a guard.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290JoinedAtOnceTests: XCTestCase {
    private let id = UUID()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290JoinedAtOnce")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Another device's event, at the revision of its first quick record unless it says otherwise.
    private func copy(_ sensors: [SensorType], revision: Int = 1, _ change: (inout Event) -> Void = { _ in }) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(id: id, startDate: at, endDate: at.addingTimeInterval(2), triggeredSensors: sensors, cloudSyncState: .synced,
                          sourceDevice: "Desk iPhone", cloudRevision: revision)
        change(&event)
        return event
    }

    /// A copy with one tripwire more is taken at the same revision. Red: refused, as nothing it compared had grown.
    func testACopyWithATripwireMoreIsTaken() {
        XCTAssertTrue(EventStore.supersedes(incoming: copy([.motion, .power]), existing: copy([.motion])))
        XCTAssertTrue(EventStore.supersedes(incoming: copy([.motion, .power, .touch]), existing: copy([.motion, .power])))
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.motion]), existing: copy([.motion])), "the same again: nothing to take")
    }

    /// Names only grow: a copy that lacks one that is here is an older one, whatever else it has more of. Red: a higher count was enough.
    func testACopyThatLacksATripwireIsRefused() {
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.motion]), existing: copy([.motion, .power])))
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.power, .touch]), existing: copy([.motion, .power])), "another in place of one")
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.motion]) { $0.sustainedCount = 5 }, existing: copy([.motion, .power]) { $0.sustainedCount = 3 }))
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.motion, .power]) { $0.sustainedCount = 2 }, existing: copy([.motion]) { $0.sustainedCount = 3 }),
                       "a name more and a lower count - a guard")
        XCTAssertTrue(EventStore.supersedes(incoming: copy([.motion], revision: 2), existing: copy([.motion, .power])), "a later revision is another matter - a guard")
    }

    /// A noise that persists is no trip of Sound's: a touch that joins it is a tripwire more, and so is Sound itself, where a sudden sound made the event its own.
    /// The other way round neither is taken back. Red: refused.
    func testWhatJoinsANoiseIsTaken() {
        let noise = copy([.audio]) { $0.persistentNoise = true }
        XCTAssertTrue(EventStore.supersedes(incoming: copy([.audio, .touch]) { $0.persistentNoise = true }, existing: noise), "a touch")
        XCTAssertTrue(EventStore.supersedes(incoming: copy([.audio]), existing: noise), "a sudden sound")
        XCTAssertFalse(EventStore.supersedes(incoming: noise, existing: copy([.audio])), "it stays Sound's own")
        XCTAssertFalse(EventStore.supersedes(incoming: noise, existing: noise), "the same again")
    }

    /// This iPhone's own record is never replaced, however many tripwires a copy has. A guard.
    func testNoCopyReplacesThisIPhonesOwn() {
        let own = copy([.motion]) { $0.sourceDevice = nil }
        XCTAssertFalse(EventStore.supersedes(incoming: copy([.motion, .power]), existing: own))
    }

    /// In the log: somebody has read the iPad's event, and then its cable was pulled too. The name arrives, the row is new again, and what is here of it stays: the
    /// small picture that this copy came without, and the photo that was downloaded. Red: the name never came.
    func testInTheLogTheNameArrivesAndTheRowIsNewAgain() throws {
        let store = EventStore(), picture = Data([1, 2, 3])
        store.completeRestore()   // a new install owes one, and takes what is older than itself for read
        store.mergeFromCloud([copy([.motion]) { $0.thumbnailData = picture }])
        var held = try XCTUnwrap(store.events.first)
        (held.mediaFilename, held.primaryCamera) = ("downloaded.jpg", "front")
        store.update(held)
        store.markAllSeen(opening: true)
        store.markAllSeen()
        XCTAssertEqual(store.newRecordCount, 0, "read - a control")

        XCTAssertEqual(store.mergeFromCloud([copy([.motion, .power])]), 1)
        let now = try XCTUnwrap(store.events.first)
        XCTAssertEqual(now.triggeredSensors, [.motion, .power])
        XCTAssertEqual(store.newRecordCount, 1, "somebody pulled its cable since it was read")
        XCTAssertEqual(now.thumbnailData, picture)
        XCTAssertEqual(now.mediaFilename, "downloaded.jpg")
        XCTAssertEqual(store.mergeFromCloud([copy([.motion])]), 0, "an older copy takes nothing back")
        store.drainIOForTesting()
    }

    // MARK: - A wrong PIN during a photo or clip

    /// Somebody moves the phone, and types a wrong PIN while the photo is held: an event of its own at once, saved with its reason from the first time on, and sent before
    /// the photo is there. The movement's has the typing as Touch, and no count. Then the wrong PIN gets its own photo. Red: a count on the movement's event, once its
    /// photo had come.
    func testAWrongPINDuringAPhotoIsAnEventOfItsOwnAtOnce() throws {
        let phone = armed()
        var sent: [UUID] = []
        phone.engine.cloudCoordinator.factPushedForTesting = { sent.append($0.id) }
        let writes = Writes()
        phone.store.switchesForTesting.checkpointObserver = { _, events, _ in writes.add(events) }
        let moved = try held(phone, .motion)
        phone.engine.noteWrongDisarmPIN()

        let typed = try XCTUnwrap(events(phone).last)
        XCTAssertNotEqual(typed.id, moved.id)
        XCTAssertEqual([typed.triggeredSensors, moved.triggeredSensors], [[.touch], [.motion]])
        XCTAssertEqual(typed.wrongPINCount, 1)
        XCTAssertEqual(typed.captureFailure, CaptureFailureReason.cameraBusy.rawValue)
        XCTAssertEqual(typed.armedSession, moved.armedSession)
        XCTAssertTrue(sent.contains(typed.id), "sent, with the photo still held")
        phone.store.drainIOForTesting()
        let next = EventStore()
        XCTAssertEqual(next.events.first { $0.id == typed.id }?.wrongPINCount, 1, "and there at the next start")
        XCTAssertEqual(Set(writes.all.compactMap { $0.first { $0.id == typed.id } }.map(\.captureFailure)), [CaptureFailureReason.cameraBusy.rawValue],
                       "with its reason in every save")

        phone.camera.releaseStills()
        wait("its own photo comes after") { self.logged(typed, phone)?.mediaFilename != nil && phone.engine.sessionPhase == .watching }
        XCTAssertEqual(events(phone).map(\.id), [moved.id, typed.id])
        XCTAssertEqual(logged(typed, phone)?.primaryCamera, "front")
        XCTAssertEqual(logged(moved, phone)?.triggeredSensors, [.motion, .touch])
        XCTAssertNil(logged(moved, phone)?.wrongPINCount)
        XCTAssertNotNil(logged(moved, phone)?.mediaFilename)
        phone.engine.disarm()
    }

    /// Three in one long clip: three events, the clip goes on, and the last has the late photo. The right PIN after them marks none of the four. Red: one event with
    /// three tries, once the clip had ended.
    func testEachOfThreeDuringALongClipIsAnEventAndTheLastGetsThePhoto() throws {
        let phone = armed({ $0.captureMode = .untilClear }, timing: { $0.untilClearIdle = 0.6; $0.untilClearMax = 30; $0.untilClearPoll = 0.02 })
        var whole: Set<UUID> = []
        phone.engine.evidencePushForTesting = { whole.insert($0.id); return .init(syncState: .synced, metaFailureWasInterference: nil) }
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        wait("its clip runs - a control") { phone.camera.clips.count == 1 && phone.engine.capturePipeline.isCapturingUntilClear }
        for number in 1...3 {
            Item290ArmedRig.pump(until: { false }, timeout: 0.35)
            phone.engine.noteWrongDisarmPIN()
            XCTAssertEqual(events(phone).filter { $0.wrongPINCount == 1 }.count, number, "at once")
            XCTAssertEqual(phone.engine.sessionPhase, .responding, "and the clip goes on, for more than its quiet time in all")
        }
        let typed = events(phone).filter { $0.wrongPINCount == 1 }
        guard typed.count == 3 else { return phone.engine.disarm() }
        wait("answered, and the last one's photo") { phone.engine.sessionPhase == .watching && self.logged(typed[2], phone)?.mediaFilename != nil }
        XCTAssertEqual(events(phone).count, 4)
        for event in typed.prefix(2) {
            wait("sent in full as well") { whole.contains(event.id) }
            XCTAssertNil(phone.store.capturesUnderWay[event.id], "and a full log doesn't keep a place for a photo that isn't coming")
            XCTAssertNil(logged(event, phone)?.mediaFilename)
            XCTAssertEqual(logged(event, phone)?.captureFailure, CaptureFailureReason.cameraBusy.rawValue)
        }
        phone.engine.disarm()
        XCTAssertEqual(events(phone).compactMap(\.ownerAttributed), [], "the right PIN marks nothing before the last wrong one")
    }

    /// iOS takes the camera from the running photo, and lets it go again. The one place for a late photo is the wrong PIN's, since the front camera shows who types: the
    /// failed photo's own event doesn't take it. Red: it went there.
    func testTheLatePhotoIsTheWrongPINsThoughTheRunningOneFails() throws {
        let phone = armed(), moved = try held(phone, .motion)
        phone.engine.noteWrongDisarmPIN()
        phone.camera.stillError = CameraController.CameraError.captureFailed
        phone.camera.interruptionReasonValue = .anotherApp
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        XCTAssertEqual(logged(moved, phone)?.captureFailure, CaptureFailureReason.interruptedByAnotherApp.rawValue, "it failed - a control")
        phone.camera.stillError = nil
        phone.camera.interruptionReasonValue = nil
        phone.camera.onSessionEvent?(.interruptionEnded)
        wait("the late photo") { events(phone).contains { $0.mediaFilename != nil } }
        XCTAssertEqual(events(phone).map(\.wrongPINCount), [nil, 1])
        XCTAssertEqual(events(phone).map { $0.mediaFilename != nil }, [false, true], "the movement's has none")
        phone.engine.disarm()
    }

    /// Somebody who knows the PIN fumbles it during the photo, gets in, and disarms before the photo is there. The wrong PIN stands by itself, and Home asks for the log.
    /// Red: it came with the photo's end, on the movement's event.
    func testAWrongPINBeforeADisarmInThePhotoStands() throws {
        let phone = armed()
        phone.engine.beginDisarmEntry()
        _ = try held(phone, .motion)
        phone.engine.noteWrongDisarmPIN()
        phone.engine.disarm()
        XCTAssertEqual(events(phone).map(\.wrongPINCount), [nil, 1], "at the disarm")
        XCTAssertEqual(events(phone).compactMap(\.ownerAttributed), [])
        let home = HomeAfterDisarm(of: phone.store, reArmNotice: false).lines
        XCTAssertTrue(home.contains { if case .firstEvent = $0 { true } else if case .event = $0 { true } else { false } }, "\(home)")
        phone.camera.releaseStills()
        wait("its photo's end changes nothing") { !phone.engine.capturePipeline.isBusy }
        XCTAssertEqual(events(phone).map(\.wrongPINCount), [nil, 1])
    }

    /// With Camera off no camera was busy, and no photo is owed. Red: no event of its own.
    func testWithCameraOffItHasNoReason() throws {
        let phone = armed({ $0.enabledSensors = [.touch, .motion] })
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(phone.engine.sessionPhase, .responding, "being answered - a control")
        phone.engine.noteWrongDisarmPIN()
        let typed = try XCTUnwrap(events(phone).last)
        XCTAssertEqual(typed.wrongPINCount, 1)
        XCTAssertNil(typed.captureFailure)
        XCTAssertNil(phone.engine.tripResponder.captureRetry)
        phone.engine.disarm()
    }

    /// A long clip goes on for as long as a late photo may wait at most: the wait counts from the clip's end, or whoever typed early in it would never have one. Red: no
    /// event of its own.
    func testAWrongPINEarlyInALongClipHasItsPhotoToo() throws {
        let phone = armed(timing: { $0.captureRetryWindow = 0.5 })
        _ = try held(phone, .motion)
        phone.engine.noteWrongDisarmPIN()
        Item290ArmedRig.pump(until: { false }, timeout: 0.8)
        phone.camera.releaseStills()
        wait("its photo") { events(phone).last?.wrongPINCount == 1 && events(phone).last?.mediaFilename != nil }
        XCTAssertEqual(events(phone).map(\.wrongPINCount), [nil, 1], "its own, not the movement's")
        phone.engine.disarm()
    }

    /// iOS lets the camera go again while the running photo is still held, and longer after the typing than a late photo may wait. The place stays the wrong PIN's, since its
    /// time begins with that photo's end. Red: its time counted as over, so the place was given away and nobody was photographed.
    func testACameraThatComesBackDuringTheAnswerCostsNoLatePhoto() throws {
        let phone = armed(timing: { $0.captureRetryWindow = 0.5 })
        _ = try held(phone, .motion)
        phone.engine.noteWrongDisarmPIN()
        Item290ArmedRig.pump(until: { false }, timeout: 0.8)
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        phone.camera.onSessionEvent?(.interruptionEnded)
        Item290ArmedRig.pump(until: { false }, timeout: 0.1)
        XCTAssertEqual(phone.engine.tripResponder.captureRetry?.eventID, events(phone).last?.id, "still its place")
        phone.camera.releaseStills()
        wait("its photo") { events(phone).last?.wrongPINCount == 1 && events(phone).last?.mediaFilename != nil }
        phone.engine.disarm()
    }

    /// Somebody types a wrong PIN as a clip that runs until it is quiet has just begun, and handles the phone until the clip is at its longest. Then it takes a while to be
    /// saved. That is longer after the typing than a late photo may wait, and the wrong PIN has its photo all the same, one of the front camera; the clip is the movement's.
    /// After a disarm during the clip nobody is photographed any more. A guard (BACKLOG 289, what no test held).
    func testAWrongPINEarlyInAFullLengthClipHasItsOwnPhoto() throws {
        for disarmed in [false, true] {
            let what = disarmed ? "disarmed during the clip" : "to its longest"
            let phone = armed({ $0.captureMode = .untilClear }, timing: {
                ($0.untilClearIdle, $0.untilClearMax, $0.untilClearPoll, $0.captureRetryWindow) = (30, 1.5, 0.02, 0.5)
            })
            let earlier = Set(events(phone).map(\.id))   // the first round's: one log for the test
            func its() -> [Event] { events(phone).filter { !earlier.contains($0.id) } }
            phone.camera.endClipProbeForTesting = { try? await Task.sleep(for: .milliseconds(600)) }   // longer than a late photo may wait, by itself
            phone.engine.beginDisarmEntry()
            phone.engine.handleTrip(.motion)
            wait("its clip runs - a control, \(what)") { phone.camera.clips.count == 1 && phone.engine.capturePipeline.isCapturingUntilClear }
            phone.engine.noteWrongDisarmPIN()
            let typed = try XCTUnwrap(its().last, what), moved = try XCTUnwrap(its().first, what)
            XCTAssertEqual([typed.wrongPINCount, moved.wrongPINCount], [1, nil], "at once, an event of its own, \(what)")
            if disarmed { phone.engine.disarm() }
            wait("the clip has ended and is saved, \(what)") { phone.camera.clipEnds == 1 && !phone.engine.capturePipeline.isBusy && self.logged(moved, phone)?.mediaFilename != nil }
            if disarmed { Item290ArmedRig.pump(until: { !phone.camera.stills.isEmpty }, timeout: 1) } else {
                wait("its own photo") { self.logged(typed, phone)?.mediaFilename != nil && phone.engine.sessionPhase == .watching }
            }
            XCTAssertEqual(phone.camera.stills.count, disarmed ? 0 : 1, what)
            XCTAssertEqual(its().map { $0.mediaFilename?.hasSuffix(".mov") }, disarmed ? [true, nil] : [true, false], what)
            XCTAssertEqual(logged(typed, phone)?.primaryCamera, disarmed ? nil : "front", what)
            XCTAssertEqual(its().map(\.wrongPINCount), [nil, 1], what)
            phone.engine.disarm()
        }
    }

    // MARK: - Another tripwire during a photo or clip

    /// Somebody moves the phone, pulls the cable and types a wrong PIN while the photo is held: each name is in the saved log at once, on an event that was called sent
    /// before and isn't now, and on its way with the photo still held. After the photo each stands there once. Red: in memory alone until the photo ended.
    func testAnotherTripwiresNameIsSavedAndSentAtOnce() throws {
        let phone = armed(), moved = try held(phone, .motion)
        var sent: [[SensorType]] = []
        phone.engine.cloudCoordinator.factPushedForTesting = { if $0.id == moved.id { sent.append($0.triggeredSensors) } }
        phone.store.setSyncState(.synced, for: moved.id)
        phone.engine.handleTrip(.power)
        let first = try saved(moved, phone)
        XCTAssertEqual(first?.triggeredSensors, [.motion, .power])
        XCTAssertEqual(first?.cloudSyncState, .pending, "there is something to send again")
        XCTAssertGreaterThan(try XCTUnwrap(first?.endDate), moved.endDate)
        phone.engine.noteWrongDisarmPIN()
        XCTAssertEqual(try saved(moved, phone)?.triggeredSensors, [.motion, .power, .touch], "the typing")
        XCTAssertEqual(sent.first, [.motion, .power], "on its way")
        XCTAssertNil(logged(moved, phone)?.mediaFilename, "the photo is still held - a control")

        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching && self.logged(moved, phone)?.mediaFilename != nil }
        XCTAssertEqual(logged(moved, phone)?.triggeredSensors, [.motion, .power, .touch])
        phone.engine.disarm()
    }

    /// The tripwire that began the event trips again, and so does one that has joined: nothing is new, so nothing is saved and nothing sent. Its end tells when the photo
    /// ended, as before. A guard.
    func testTheSameTripwireAgainSavesAndSendsNothing() throws {
        let phone = armed()
        _ = try held(phone, .motion)
        phone.engine.handleTrip(.power)
        phone.store.drainIOForTesting()
        let writes = Writes()
        var sent = 0
        phone.store.switchesForTesting.checkpointObserver = { _, events, _ in writes.add(events) }
        phone.engine.cloudCoordinator.factPushedForTesting = { _ in sent += 1 }
        for sensor in [SensorType.motion, .power, .motion] { phone.engine.handleTrip(sensor) }
        phone.store.drainIOForTesting()
        XCTAssertEqual(writes.all.count, 0)
        XCTAssertEqual(sent, 0)
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        phone.engine.disarm()
    }

    /// A noise that persists has its photo held, and a sudden sound comes: the event is Sound's own at once, and stays it when the photo's end writes back its older copy.
    /// Red: at the photo's end.
    func testASuddenSoundMakesANoisesEventItsOwnAtOnce() throws {
        let phone = armed()
        phone.camera.holdStills = true
        XCTAssertTrue(phone.engine.tripResponder.handleANoiseThatPersists(), "its event - a control")
        wait("its photo is held - a control") { phone.camera.stills.count == 1 }
        let noise = try XCTUnwrap(events(phone).last)
        XCTAssertEqual(try saved(noise, phone)?.persistentNoise, true, "a control")
        phone.engine.handleTrip(.audio)
        XCTAssertEqual(try saved(noise, phone)?.persistentNoise, false, "it only began as a noise's")
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        XCTAssertEqual(logged(noise, phone)?.persistentNoise, false)
        XCTAssertEqual(logged(noise, phone)?.triggeredSensors, [.audio])
        phone.engine.disarm()
    }

    /// Whoever holds an older copy of an event writes it back: it takes no name away, and makes no noise of a sound. Red: it did both.
    func testAnOlderCopyTakesNoNameBack() {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var older = Event(id: id, startDate: at, endDate: at, triggeredSensors: [.audio])
        older.persistentNoise = true
        var now = older
        now.triggeredSensors = [.audio, .power]
        now.soundTripsInIt()
        let kept = EventStore.preservingMonotonicFields(current: now, incoming: older)
        XCTAssertEqual(kept.triggeredSensors, [.audio, .power])
        XCTAssertEqual(kept.persistentNoise, false)
        XCTAssertEqual(EventStore.preservingMonotonicFields(current: older, incoming: now), now, "the newer one goes in as it is")
        XCTAssertEqual(EventStore.preservingMonotonicFields(current: older, incoming: older).persistentNoise, true, "a noise stays one - a guard")
    }

    /// A long handling's event is saved every two seconds at most, to spare the storage. A tripwire that is new to it doesn't wait for that. Red: it did, for up to
    /// half a minute.
    func testAFloodsNewNameIsSavedAtOnce() throws {
        let phone = armed(timing: { $0.floodCaptureInterval = 600 })
        func trip(_ sensor: SensorType) {
            phone.engine.handleTrip(sensor)
            wait("answered - a control") { phone.engine.sessionPhase == .watching && !phone.engine.capturePipeline.isBusy }
        }
        trip(.power)
        for _ in 1...11 { trip(.motion) }
        let flood = try XCTUnwrap(events(phone).first { $0.id == phone.engine.liveFloodAnchorID }, "a flood - a control")
        for _ in 1...4 { trip(.motion) }   // more than fifteen in all, or the cable would have an event of its own
        XCTAssertLessThan(try XCTUnwrap(try saved(flood, phone)?.sustainedCount), try XCTUnwrap(logged(flood, phone)?.sustainedCount), "its count waits - a control")
        phone.engine.handleTrip(.power)
        XCTAssertEqual(try saved(flood, phone)?.triggeredSensors, [.motion, .power])
        XCTAssertEqual(try saved(flood, phone)?.sustainedCount, logged(flood, phone)?.sustainedCount, "and the count with it")
        phone.engine.disarm()
    }

    /// A long handling's number is saved every two seconds at most. So a stop may cost what came in the last two seconds, and never more: what was saved once is there at
    /// every later stop, and at the start after it, though the journal still has the event's first line. A guard (BACKLOG 289, what no test held).
    func testAStopCostsAFloodsNumberItsLastTwoSecondsAtMost() throws {
        let phone = armed({ $0.enabledSensors = [.touch, .motion, .power] }), folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        phone.store.switchesForTesting.journalIsLeftAlone = true
        let began = ContinuousClock.now
        var seconds = 0.0
        phone.engine.lapseClockForTesting = { began + .seconds(seconds) }
        func trip() {
            seconds += 0.4
            phone.engine.handleTrip(.motion)
            wait("answered - a control") { phone.engine.sessionPhase == .watching }
        }
        for _ in 1...12 { trip() }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
        var counted: [(at: Double, number: Int)] = [], stops: [(stop: Item290Stop, number: Int)] = []
        for _ in 1...20 {
            trip()
            counted.append((seconds, try XCTUnwrap(phone.store.events.first { $0.id == flood }?.sustainedCount)))
            phone.store.drainIOForTesting()
            let stop = Item290Stop.now(after: "\(counted.count) trips more", in: folder)
            let log = try StoredJSON.decode([Event].self, from: XCTUnwrap(stop.log, "a log - a control"))
            let saved = log.first { $0.id == flood }?.sustainedCount ?? 0
            XCTAssertGreaterThanOrEqual(saved, counted.last { $0.at <= seconds - 2 }?.number ?? 0, "\(stop.after): older than two seconds")
            XCTAssertGreaterThanOrEqual(saved, stops.last?.number ?? 0, "\(stop.after): what was saved before")
            if saved != stops.last?.number { stops.append((stop, saved)) }
        }
        XCTAssertGreaterThan(stops.count, 3, "saved again and again - a control")
        XCTAssertLessThan(stops.count, 8, "and not at each trip - a control")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        for (stop, number) in stops {
            XCTAssertNotNil(stop.journal.map { EventStore.journaledEvents(in: $0) }?.first { $0.id == flood }, "its first line is in the journal - a control")
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).events.first { $0.id == flood }?.sustainedCount, number, "at the start after \(stop.after)")
        }
    }

    /// A long handling is in iCloud, the cable is pulled, and Malinois is stopped before anything of that has gone: the next start sends the event with the name. Red: the
    /// saved log hadn't the name.
    func testANameThatJoinedAFloodGoesWithTheNextStart() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        let phone = try await Item265Rig.phone(timing: timing) {
            $0.gracePeriodSeconds = 0
            $0.enabledSensors = [.touch, .motion, .power]
        }
        await Item265Rig.launchReadIsOver(phone)
        await Item265Rig.arm(phone)
        for sensor in [.power] + Array(repeating: SensorType.motion, count: 16) {
            phone.engine.handleTrip(sensor)
            await Item265Rig.waitUntil(timeout: 3) { phone.engine.state == .armed }
        }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control"), name = "meta-v2-" + flood.uuidString
        func row(_ phone: Item265Phone) -> Event? { phone.store.events.first { $0.id == flood } }
        await phone.engine.exfiltrate(try XCTUnwrap(row(phone)), as: .again)
        let whole = await Item265Rig.waitUntil(timeout: 5) { row(phone)?.cloudSyncState == .synced && !phone.engine.pendingSweepActive }
        XCTAssertTrue(whole, "all of it is in iCloud - a control")
        let gate = Item265Gate()
        defer { gate.open() }
        phone.saves.gate = { $0.recordID.recordName == name ? gate : nil }
        phone.engine.handleTrip(.motion)   // the save that a further one waits two seconds for
        phone.engine.handleTrip(.power)
        XCTAssertEqual(row(phone)?.triggeredSensors, [.motion, .power], "it joined - a control")
        phone.store.drainIOForTesting()

        var arrived: [[SensorType]] = []
        let next = try await Item265Rig.phone(enrollment: phone.enrollment, store: EventStore(), answering: { saves in
            saves.answer = { record in
                if record.recordID.recordName == name { arrived.append(CloudExfiltrator.event(from: record)?.triggeredSensors ?? []) }
                return nil
            }
        })
        let gone = await Item265Rig.waitUntil(timeout: 5) { row(next)?.cloudSyncState == .synced && !arrived.isEmpty }
        XCTAssertTrue(gone, "the next start sends it")
        XCTAssertEqual(arrived.last, [.motion, .power])
        phone.engine.disarm()
    }

    // MARK: - The sending of a name

    /// A phone whose iCloud is stood in for, armed, with a movement's photo held and its first quick record on the way: waiting at `gate`, unless that is open.
    private func sending(through gate: Item265Gate) async throws -> (phone: Item265Phone, moved: Event, arrived: Arrived) {
        let phone = try await Item265Rig.phone {
            $0.gracePeriodSeconds = 0
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            ($0.captureMode, $0.cameraPosition, $0.cameraReadiness, $0.illumination) = (.photo, .front, .batterySaver, .off)
        }
        await Item265Rig.launchReadIsOver(phone)
        let live = await Item265Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        await Item265Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        let moved = try XCTUnwrap(Item290ArmedRig.incidents(phone.store).first), name = "meta-v2-" + moved.id.uuidString, arrived = Arrived()
        phone.saves.gate = { $0.recordID.recordName == name ? gate : nil }
        phone.saves.answer = { record in
            guard record.recordID.recordName == name else { return nil }
            arrived.tried.append(CloudExfiltrator.event(from: record)?.triggeredSensors ?? [])
            return arrived.answer
        }
        let onItsWay = await Item265Rig.waitUntil(timeout: 5) { phone.camera.stills.count == 1 && (gate.opened ? arrived.tried.count == 1 : gate.waiting) }
        XCTAssertTrue(onItsWay, "its photo is held, and its first record on the way - a control")
        return (phone, moved, arrived)
    }

    /// What the stand-in was asked to save of the event's record: the tripwires of each try, and what it answers.
    @MainActor private final class Arrived {
        var tried: [[SensorType]] = []
        var answer: Error?
    }

    /// Three names join while the event's first record waits for iCloud: one sending has all three. Then the photo comes, and the event is sent whole. Red: three.
    func testThreeNamesBehindAWaitingRecordAreSentOnce() async throws {
        let gate = Item265Gate(), (phone, moved, arrived) = try await sending(through: gate)
        for sensor in [SensorType.power, .touch, .audio] { phone.engine.handleTrip(sensor) }
        gate.open()
        await Item265Rig.waitUntil(timeout: 5) { arrived.tried.count > 1 }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(arrived.tried, [[.motion], [.audio, .motion, .power, .touch]])
        phone.engine.handleTrip(.vision)
        let another = await Item265Rig.waitUntil(timeout: 5) { arrived.tried.count == 3 }
        XCTAssertTrue(another, "one that joins later goes by itself")
        phone.camera.releaseStills()
        let whole = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, moved)?.cloudSyncState == .synced }
        XCTAssertTrue(whole, "sent whole after the photo")
        XCTAssertEqual(phone.saves.landed("photo-front-v2-" + moved.id.uuidString).count, 1)
        phone.engine.disarm()
    }

    /// The network answers nothing: a name is tried once, so that the photo's own sending isn't held up behind it, and no alarm starts for it. The event waits, and goes
    /// whole after its photo. Red: three tries.
    func testANameIsTriedOnceAndStartsNoAlarm() async throws {
        let gate = Item265Gate()
        gate.open()
        let (phone, moved, arrived) = try await sending(through: gate)
        arrived.answer = CKError(.networkFailure)
        phone.engine.handleTrip(.power)
        await Item265Rig.waitUntil(timeout: 5) { arrived.tried.count > 1 }
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(arrived.tried, [[.motion], [.motion, .power]], "tried once")
        XCTAssertNil(phone.engine.escalation)
        XCTAssertNotEqual(Item265Rig.logged(phone, moved)?.cloudSyncState, .synced, "it waits")
        arrived.answer = nil
        phone.camera.releaseStills()
        let whole = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, moved)?.cloudSyncState == .synced }
        XCTAssertTrue(whole, "sent whole after the photo")
        phone.engine.disarm()
    }

    /// The photo has ended while the name still waits for its turn: the event's own full sending has the name, so the name's stands back. Red: it went before.
    func testANameStandsBackBehindTheFullSending() async throws {
        let gate = Item265Gate(), (phone, moved, arrived) = try await sending(through: gate)
        phone.engine.handleTrip(.power)
        phone.camera.releaseStills()
        let answered = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .watching }
        XCTAssertTrue(answered, "the photo has ended - a control")
        gate.open()
        let whole = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, moved)?.cloudSyncState == .synced }
        XCTAssertTrue(whole, "sent whole")
        XCTAssertEqual(arrived.tried, [[.motion], [.motion, .power]], "its first record, and the full one")
        phone.engine.disarm()
    }

    /// The same, and iCloud refuses the full sending: the saved log has the event with the name, waiting, and the next run brings the name. A guard.
    func testANameThatStoodBackGoesWithTheNextRunWhereTheFullSendingFails() async throws {
        let gate = Item265Gate(), (phone, moved, arrived) = try await sending(through: gate), name = "meta-v2-" + moved.id.uuidString
        var isRefused = true
        phone.saves.answer = { record in
            guard record.recordID.recordName == name, let tripwires = CloudExfiltrator.event(from: record)?.triggeredSensors else { return nil }
            arrived.tried.append(tripwires)
            return isRefused && tripwires.contains(.power) ? CKError(.quotaExceeded) : nil
        }
        phone.engine.handleTrip(.power)
        phone.camera.releaseStills()
        let answered = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .watching }
        XCTAssertTrue(answered, "the photo has ended - a control")
        gate.open()
        let failed = await Item265Rig.waitUntil(timeout: 5) { arrived.tried.contains([.motion, .power]) && !phone.store.isUploading(moved.id) }
        XCTAssertTrue(failed, "the full sending was refused - a control")
        phone.store.drainIOForTesting()
        let left = EventStore().events.first { $0.id == moved.id }
        XCTAssertEqual(left?.triggeredSensors, [.motion, .power])
        XCTAssertNotEqual(left?.cloudSyncState, .synced, "a start would send it again")
        (isRefused, arrived.tried) = (false, [])
        await phone.engine.retryPendingSync()
        let whole = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, moved)?.cloudSyncState == .synced }
        XCTAssertTrue(whole)
        XCTAssertEqual(arrived.tried.last, [.motion, .power])
        phone.engine.disarm()
    }

    /// A wrong PIN typed while the photo is held: its own quick record arrives, with its count, with that photo and every full sending still held. The tests above see alone
    /// that this sending is asked for. A guard.
    func testAWrongPINsQuickRecordArrivesWhileThePhotoIsHeld() async throws {
        let gate = Item265Gate(), full = Item265Gate()
        gate.open()
        let (phone, moved, _) = try await sending(through: gate)
        phone.engine.evidencePushForTesting = { _ in
            await full.wait()
            return .init(syncState: .synced, metaFailureWasInterference: nil)
        }
        var arrived: [Event] = []
        phone.saves.answer = { record in
            if let event = CloudExfiltrator.event(from: record) { arrived.append(event) }
            return nil
        }
        phone.engine.noteWrongDisarmPIN()
        let typed = try XCTUnwrap(Item290ArmedRig.incidents(phone.store).first { $0.wrongPINCount == 1 })
        let isThere = await Item265Rig.waitUntil(timeout: 5) { arrived.contains { $0.id == typed.id } }
        XCTAssertTrue(isThere, "\(arrived.map(\.triggeredSensors))")
        XCTAssertEqual(arrived.first { $0.id == typed.id }?.wrongPINCount, 1)
        XCTAssertNil(Item265Rig.logged(phone, moved)?.mediaFilename, "the photo is still held - a control")
        full.open()
        phone.camera.releaseStills()
        phone.engine.disarm()
    }

    /// An upload run's sending of the same event is no such reason: it may be from before the name. A guard.
    func testANameIsSentBehindAnUploadRunsSending() async throws {
        let gate = Item265Gate(), (phone, moved, arrived) = try await sending(through: gate)
        let run = Task { await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, moved)), as: .again) }
        try await Task.sleep(for: .milliseconds(100))
        phone.engine.handleTrip(.power)
        gate.open()
        _ = try await run.value
        let all = await Item265Rig.waitUntil(timeout: 5) { arrived.tried.count == 3 }
        XCTAssertTrue(all, "\(arrived.tried)")
        phone.camera.releaseStills()
        let whole = await Item265Rig.waitUntil(timeout: 5) { phone.saves.landed("photo-front-v2-" + moved.id.uuidString).count == 1 }
        XCTAssertTrue(whole, "and its photo after it")
        phone.engine.disarm()
    }

    /// With iCloud backup off a name is saved and not sent. A guard.
    func testWithBackupOffANameIsSavedAlone() throws {
        let phone = armed({ $0.cloudBackup = false }), moved = try held(phone, .motion)
        var sent = 0
        phone.engine.cloudCoordinator.factPushedForTesting = { _ in sent += 1 }
        phone.engine.handleTrip(.power)
        XCTAssertEqual(try saved(moved, phone)?.triggeredSensors, [.motion, .power])
        XCTAssertEqual(sent, 0)
        phone.camera.releaseStills()
        phone.engine.disarm()
    }

    // MARK: - The phone

    /// The logs that a store saved, as its file queue wrote them.
    private final class Writes: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [[Event]] = []
        func add(_ events: [Event]) { lock.withLock { list.append(events) } }
        var all: [[Event]] { lock.withLock { list } }
    }

    /// Armed with Touch, Motion, Power and the front camera's photos, in Stealth, unless `configure` says otherwise; iCloud takes every full send.
    private func armed(_ configure: (AppSettings) -> Void = { _ in }, timing change: (inout EngineTiming) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        (timing.sustainedIdleClear, timing.alertDuration, timing.disarmEntryTimeout, timing.disarmEntryCeiling) = (30, 30, 60, 120)
        change(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            ($0.captureMode, $0.cameraPosition, $0.cameraReadiness, $0.illumination) = (.photo, .front, .batterySaver, .off)
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        Item290ArmedRig.arm(phone)
        return phone
    }

    /// A trip of `sensor` whose photo is held: its event.
    private func held(_ phone: Item290ArmedPhone, _ sensor: SensorType) throws -> Event {
        phone.camera.holdStills = true
        let taken = phone.camera.stills.count
        phone.engine.handleTrip(sensor)
        wait("its photo is held - a control") { phone.camera.stills.count == taken + 1 }
        return try XCTUnwrap(events(phone).last)
    }

    /// The events of trips and wrong PINs, the oldest first.
    private func events(_ phone: Item290ArmedPhone) -> [Event] { Item290ArmedRig.incidents(phone.store).reversed() }
    private func logged(_ event: Event, _ phone: Item290ArmedPhone) -> Event? { phone.store.events.first { $0.id == event.id } }

    /// The event as the saved log has it now, which a start after a stop would read.
    private func saved(_ event: Event, _ phone: Item290ArmedPhone) throws -> Event? {
        phone.store.drainIOForTesting()
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.json")
        return try StoredJSON.decode([Event].self, from: Data(contentsOf: log)).first { $0.id == event.id }
    }

    private func wait(_ what: String, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 5), what, line: line)
    }
}
