//
//  Item290VisionAfterAMoveTests.swift
//  MalinoisTests
//
//  After somebody has moved the phone Vision takes what its camera then faces, a wall perhaps, as the normal view, and nothing said that it may see nobody. The
//  screen of a "Device motion" event says so now, where Vision was watching (ADR 0132's fact `visionWatchedTheMove`). The event gets the fact as it is made, or as a
//  movement joins its photo or a flood. Written before the line and before the fact was set, each red at its commit unless marked a guard.
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item290VisionAfterAMoveTests: XCTestCase {
    private static let words = "If this iPhone was moved, its camera may have faced something else from then on, and Vision may have missed somebody."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290VisionAfterAMove")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The line

    /// The real screen: the line stands under what triggered the event, and not on an event that Vision wasn't watching, nor beside the right PIN's mark, where the
    /// disarm followed at once. Red: no line.
    func testTheScreenSaysThatVisionMayHaveMissedSomebody() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        func screen(_ event: Event) throws -> (shown: [String], frames: [String: CGRect]) {
            let screen = try shownOnScreen(NavigationStack { EventDetailView(event: event) }
                .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.engine.cloud)
                .environmentObject(phone.settings))
            XCTAssertTrue(screen.shown.contains("Triggered by"), "the screen's facts are laid out - a control: \(screen.shown)")
            return screen
        }
        let moved = try screen(event { $0.visionWatchedTheMove = true })
        XCTAssertTrue(moved.shown.contains(Self.words), "\(moved.shown)")
        XCTAssertGreaterThan(moved.frames[Self.words]?.minY ?? 0, moved.frames["Triggered by"]?.minY ?? .infinity, "under it")
        XCTAssertFalse(try screen(event()).shown.contains(Self.words), "Vision wasn't watching")
        XCTAssertFalse(try screen(event { ($0.visionWatchedTheMove, $0.ownerAttributed) = (true, true) }).shown.contains(Self.words), "the right PIN followed")
    }

    // MARK: - When the fact is set

    /// The phone is moved while Vision watches: the event has the fact from its first write on, in its line in the journal too. A touch says nothing of a move. Red: no
    /// fact.
    func testAMovementWhileVisionWatchesHasTheFactAtOnce() throws {
        let phone = try armed()
        phone.engine.handleTrip(.motion)
        let made = try XCTUnwrap(Item290ArmedRig.incidents(phone.store).first)
        XCTAssertEqual(made.visionWatchedTheMove, true)
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting), log = folder.appendingPathComponent("events.json")
        XCTAssertEqual(Item290Stop.now(after: "", in: folder).lines.first { $0.id == made.id }?.visionWatchedTheMove, true, "in its line in the journal")
        phone.store.drainIOForTesting()
        let saved = try StoredJSON.decode([Event].self, from: Data(contentsOf: log)).first { $0.id == made.id }
        XCTAssertEqual(saved?.visionWatchedTheMove, true, "and in the saved log")
        XCTAssertTrue(watchesAgain(phone))
        phone.engine.handleTrip(.touch)
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.triggeredSensors, [.touch], "a control")
        XCTAssertNil(Item290ArmedRig.incidents(phone.store).first?.visionWatchedTheMove)
        XCTAssertTrue(watchesAgain(phone))
        phone.engine.disarm()
    }

    /// Vision is off, or hasn't judged a picture yet, or iOS has taken its camera: it can't have taken a new view for the normal one, so nothing is noted. A guard.
    func testWhereVisionDoesNotWatchNothingIsNoted() throws {
        for what in ["off", "no picture yet", "interrupted"] {
            let phone = try armed(vision: what != "off", hasJudgedAPicture: what == "interrupted")
            if what == "interrupted" { phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
            XCTAssertFalse(phone.engine.visionIsWatching, "\(what) - a control")
            phone.engine.handleTrip(.motion)
            XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.triggeredSensors, [.motion], "\(what) - a control")
            XCTAssertNil(Item290ArmedRig.incidents(phone.store).first?.visionWatchedTheMove, what)
            XCTAssertTrue(watchesAgain(phone))
            phone.engine.disarm()
        }
    }

    /// Somebody touches the phone, and moves it while the photo is taken: the movement joins the touch's event, and the fact with it, by what Vision did at that moment. It
    /// watched then and was interrupted since; or it was interrupted then. The next event has nothing of it. Red: no fact.
    func testAMovementThatJoinsAPhotoBringsTheFact() throws {
        for watched in [true, false] {
            let phone = try armed(), before = Set(phone.store.events.map(\.id))
            phone.camera.holdStills = true
            phone.engine.handleTrip(.touch)
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.camera.stills.count == 1 }, timeout: 3), "its photo is held - a control")
            if !watched { phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
            phone.engine.handleTrip(.motion)
            if watched { phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
            phone.camera.releaseStills()
            XCTAssertTrue(watchesAgain(phone))
            let made = Item290ArmedRig.incidents(phone.store).filter { !before.contains($0.id) }
            XCTAssertEqual(made.map(\.triggeredSensors), [[.motion, .touch]], "one event - a control")
            XCTAssertEqual(made.first?.visionWatchedTheMove, watched ? true : nil)
            phone.engine.disarm()
        }
    }

    /// In a long handling the first movement has an event of its own, and the next joins the handling's: its record has the fact then, and none of its photos, or a
    /// hundred events would say the same. Red: no fact.
    func testAMovementInAFloodIsNotedOnItsRecordAlone() throws {
        let phone = try armed {
            $0.sustainedIdleClear = 30
            $0.floodCaptureInterval = 0
        }
        for number in 1...11 {
            phone.engine.handleTrip(.touch)
            XCTAssertTrue(watchesAgain(phone), "trip \(number) is answered - a control")
        }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
        func record() -> Event? { phone.store.events.first { $0.id == flood } }
        XCTAssertNil(record()?.visionWatchedTheMove, "touches alone")
        for _ in 0..<5 where record()?.triggeredSensors != [.motion, .touch] {
            phone.engine.handleVisionFrameEvaluated()
            XCTAssertTrue(phone.engine.visionIsWatching, "a control")
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(watchesAgain(phone))
        }
        XCTAssertEqual(record()?.triggeredSensors, [.motion, .touch], "it joined - a control")
        XCTAssertEqual(record()?.visionWatchedTheMove, true)
        func photos() -> [Event] { Item290ArmedRig.incidents(phone.store).filter { $0.sustainedCount != nil && $0.id != flood && $0.triggeredSensors.contains(.motion) } }
        for _ in 0..<5 where photos().isEmpty {
            phone.engine.handleVisionFrameEvaluated()
            phone.engine.handleTrip(.motion)
            Item290ArmedRig.pump(until: { !photos().isEmpty }, timeout: 1)
        }
        XCTAssertFalse(photos().isEmpty, "it took a photo - a control")
        XCTAssertEqual(photos().compactMap(\.visionWatchedTheMove), [])
        phone.engine.disarm()
    }

    /// After each photo the camera starts again and gives Vision its next picture a moment later, and what it shows then is Vision's normal view. So a movement in that
    /// moment has the fact, both while the camera starts and while its first picture is awaited. Once the wait is an outage, which has an entry of its own, it hasn't.
    /// Red: no fact while the camera starts.
    func testAMovementRightAfterAPhotoHasTheFact() throws {
        for (what, kind) in [("the camera starts", VisionWatch.Cause.notStarted), ("its first picture is awaited", .noPictures), ("an outage", .noPictures)] {
            let phone = try armed { $0.tripwireOutageThreshold = what == "an outage" ? 0.4 : 30 }
            if kind == .notStarted { phone.camera.warmUpDelay = 1 }
            phone.engine.handleTrip(.touch)
            func stop() -> VisionWatch.Cause? { phone.engine.outages.visionStop.flatMap { $0.opened == (what == "an outage") ? $0.kind : nil } }
            XCTAssertTrue(Item290ArmedRig.pump(until: { stop() == kind && phone.engine.sessionPhase == .watching && !phone.engine.capturePipeline.isBusy }, timeout: 5),
                          "\(what) - a control")
            phone.engine.handleTrip(.motion)
            let made = Item290ArmedRig.incidents(phone.store).first
            XCTAssertEqual(made?.triggeredSensors, [.motion], "\(what) - a control")
            XCTAssertEqual(made?.visionWatchedTheMove, what == "an outage" ? nil : true, what)
            phone.camera.warmUpDelay = 0
            XCTAssertTrue(watchesAgain(phone))
            phone.engine.disarm()
        }
    }

    /// An armed phone with a camera, on a charger, whose Vision has judged a picture unless `hasJudgedAPicture` says otherwise.
    private func armed(vision: Bool = true, hasJudgedAPicture: Bool = true, _ configure: (inout EngineTiming) -> Void = { _ in }) throws -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        configure(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = vision ? [.touch, .motion, .camera, .vision] : [.touch, .motion, .camera]
            ($0.captureMode, $0.cameraPosition, $0.cameraReadiness, $0.illumination) = (.photo, .front, .auto, .off)
        }
        phone.engine.chargingForTesting = true
        phone.camera.visionTapActive = true
        Item290ArmedRig.arm(phone)
        XCTAssertTrue(watchesAgain(phone), "a control")
        if hasJudgedAPicture { phone.engine.handleVisionFrameEvaluated() }
        XCTAssertEqual(phone.engine.visionIsWatching, vision && hasJudgedAPicture, "a control")
        return phone
    }

    /// Waits until the phone is done with a trip.
    private func watchesAgain(_ phone: Item290ArmedPhone) -> Bool {
        Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching && !phone.engine.capturePipeline.isBusy }, timeout: 5)
    }

    private func event(_ change: (inout Event) -> Void = { _ in }) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion])
        change(&event)
        return event
    }
}
