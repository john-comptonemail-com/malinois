//
//  Item290VisionPicturesTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 13: Vision is on and the camera runs, but no picture comes from it, at the arm or from some moment of the night on. Somebody could
//  have stood before the phone all night, and the log said nothing. Ruled 2026-12-27: an entry once the camera has run for 30 seconds without giving Vision a
//  picture, whatever the reason. Written before the change, red at that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290VisionPicturesTests: XCTestCase {

    /// The uptime clock that outages and pictures are timed on.
    private final class Clock { var now: TimeInterval = 100 }

    private struct Rig {
        let phone: Item290ArmedPhone
        let clock: Clock
        /// The entries that the test's earlier phones left in the folder they share.
        let before: Set<UUID>
        var engine: MonitoringEngine { phone.engine }
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290VisionPictures")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Vision on, the camera kept warm whatever the charger does, photos with the front one. `threshold` stands for the 30 seconds.
    private func rig(threshold: TimeInterval, tap: Bool? = true, startsWithin: TimeInterval? = nil, _ configure: (AppSettings) -> Void = { _ in }) throws -> Rig {
        var timing = EngineCharacterizationTests.fastTiming
        timing.tripwireOutageThreshold = threshold
        if let startsWithin { timing.warmUpDeadline = startsWithin }
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .camera, .vision]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.cameraReadiness = .instant
            $0.illumination = .off
            configure($0)
        }
        phone.camera.visionTapActive = tap
        phone.engine.chargingForTesting = true
        let clock = Clock()
        phone.engine.outageClockForTesting = { clock.now }
        try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor).uptimeForTesting = { clock.now }
        return Rig(phone: phone, clock: clock, before: Set(phone.store.events.map(\.id)))
    }

    private func pictures(_ rig: Rig, _ count: Int = 1, takenAt: TimeInterval? = nil) {
        let luma = [UInt8](repeating: 120, count: VisionFrame.width * VisionFrame.height)
        for _ in 0..<count { rig.phone.camera.onVisionFrame?(VisionFrame(luma: luma, takenAt: takenAt), nil) }
    }

    /// Vision's entries of this phone, oldest first.
    private func said(_ rig: Rig) -> [String] {
        rig.phone.store.events.filter { !rig.before.contains($0.id) }.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("vision") }
    }

    private func wait(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    /// Armed, and Vision has judged pictures. It waits a second once the Calibrated card has gone and the screen is dark (ADR 0123): that second is over here, on Vision's own
    /// clock alone, since the outages' stands still. Of the five pictures the first ends the wait, three settle, and the last is compared.
    private func watchingWithPictures(_ rig: Rig) {
        let clock = rig.clock, itsWait = VisionMonitor.waitAfterALight, vision = rig.engine.monitorForTesting(.vision) as? VisionMonitor
        vision?.uptimeForTesting = { clock.now }   // a second arm in a test begins its own second, so its clock is not ahead already
        Item290ArmedRig.arm(rig.phone)
        vision?.uptimeForTesting = { clock.now + itsWait }
        pictures(rig, 5)
        XCTAssertTrue(rig.engine.outages.visionRan, "Vision sees - a control")
    }

    /// The camera runs and gives Vision nothing, because iOS refused it, or for a reason that Malinois doesn't know: the entry, in the approved words. Once Vision sees
    /// again, the second entry says for how long it didn't. Red: neither.
    func testACameraThatGivesVisionNoPictureHasItsEntry() throws {
        for tap in [false, true, nil] as [Bool?] {
            let rig = try rig(threshold: 0.3, tap: tap)
            Item290ArmedRig.arm(rig.phone)
            Item290ArmedRig.pump(until: { !self.said(rig).isEmpty }, timeout: 2)
            XCTAssertEqual(said(rig), ["visionNoPictures"], "Vision's connection: \(String(describing: tap))")
            XCTAssertEqual(rig.phone.store.events.first { $0.stateChange == "visionNoPictures" }?.sensorSummary,
                           "Vision tripwire unavailable while armed: the camera ran, but Vision got no pictures from it")
            rig.clock.now += 90
            rig.phone.camera.visionTapActive = true
            pictures(rig, 5)
            XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.90"], "Vision's connection: \(String(describing: tap))")
            rig.engine.disarm()
        }
    }

    /// The pictures stop in the middle of the night, and the camera goes on. The next look, every five minutes, finds that none has come for 30 seconds: one entry,
    /// and its end counts from the last picture. Not the time off the screen, in which none can come. Red: nothing.
    func testPicturesThatStopInTheNightAreToldAtTheNextLook() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.clock.now += 29
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), [], "29 seconds")
        rig.engine.noteOutagesAppLeft()
        rig.clock.now += 600
        rig.engine.noteOutagesAppReturned()
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), [], "and ten minutes off the screen")
        rig.clock.now += 1
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionNoPictures"], "30 seconds on it")
        rig.clock.now += 300
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionNoPictures"], "once")
        pictures(rig, 5)
        XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.330"])
        rig.engine.disarm()
    }

    /// A photo takes the camera, which starts again after it: the 30 seconds begin anew, or a night with many photos would have an entry that nobody caused. Red: no
    /// entry at all.
    func testAPhotoBeginsTheWaitAnew() throws {
        let rig = try rig(threshold: 1.2)
        Item290ArmedRig.arm(rig.phone)
        wait(0.7)
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 && rig.engine.sessionPhase == .watching }, timeout: 3), "a photo - a control")
        wait(0.8)
        XCTAssertEqual(said(rig), [], "less than the time since the photo")
        Item290ArmedRig.pump(until: { !self.said(rig).isEmpty }, timeout: 3)
        XCTAssertEqual(said(rig), ["visionNoPictures"])
        rig.engine.disarm()
    }

    /// A photo that still has the camera as the 30 seconds end stops the wait: what follows it begins one anew. Red: no entry at all.
    func testAWaitThatEndsDuringAPhotoSaysNothing() throws {
        let rig = try rig(threshold: 0.6)
        Item290ArmedRig.arm(rig.phone)
        rig.phone.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        wait(1)
        XCTAssertTrue(rig.engine.capturePipeline.isBusy, "the photo is being taken - a control")
        XCTAssertEqual(said(rig), [], "it has the camera")
        rig.phone.camera.releaseStills()
        Item290ArmedRig.pump(until: { !self.said(rig).isEmpty }, timeout: 4)
        XCTAssertEqual(said(rig), ["visionNoPictures"], "and after it none came")
        rig.engine.disarm()
    }

    /// A camera that gave no picture is asked for again after a photo, and doesn't start: that is what the entry says, not that it ran. Red: "didn't start" only where no
    /// wait for a picture was there before it (a guard).
    func testACameraThatDoesNotStartAgainHasThatCause() throws {
        let rig = try rig(threshold: 2)   // the photo and its end have to come before it, on a slow Simulator too
        Item290ArmedRig.arm(rig.phone)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.outages.visionStop?.kind != .notStarted }, timeout: 0.5), "it runs - a control")
        rig.phone.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 }, timeout: 1), "a photo - a control")
        rig.phone.camera.notRunningAfterStart = [.front]
        rig.phone.camera.releaseStills()
        Item290ArmedRig.pump(until: { !self.said(rig).isEmpty }, timeout: 6)
        XCTAssertEqual(said(rig), ["visionNotStarted"])
        rig.engine.disarm()
    }

    /// Vision leaves pictures out on purpose: around a photo's light, and while the lens changes. They come all the same, so the camera is not one without pictures. A
    /// guard, for the wait after the start and for the look every five minutes; once they stop, the look says so.
    func testPicturesThatVisionLeavesOutCount() throws {
        let started = try rig(threshold: 0.6)
        Item290ArmedRig.arm(started.phone)
        started.engine.suppressVision(for: 3_600)
        pictures(started)
        wait(1)
        XCTAssertFalse(started.engine.outages.visionRan, "none was judged - a control")
        XCTAssertEqual(said(started), [], "after the start")
        started.engine.disarm()
        let night = try rig(threshold: 30)
        Item290ArmedRig.arm(night.phone)
        night.engine.suppressVision(for: 3_600)
        for _ in 0..<5 {
            pictures(night, for: 300)
            night.engine.runArmedCheck()
        }
        XCTAssertFalse(night.engine.outages.visionRan, "none was judged - a control")
        XCTAssertEqual(said(night), [], "in the night")
        night.clock.now += 31
        night.engine.runArmedCheck()
        XCTAssertEqual(said(night), ["visionNoPictures"], "and none for 31 seconds")
        night.engine.disarm()
    }

    /// While a photo has the camera no picture comes, and the look says nothing; while iOS has it the look names that. A guard for the first.
    func testTheLookSaysNothingWhileSomethingElseHasTheCamera() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.phone.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 }, timeout: 3), "a photo is being taken - a control")
        rig.clock.now += 45
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), [])
        rig.phone.camera.releaseStills()
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.sessionPhase == .watching && rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 3),
                      "the photo is there, and Vision waits for its first picture")
        pictures(rig)
        rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.clock.now += 45
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionInterrupted"], "and with iOS's own cause it doesn't wait for the timer")
        rig.engine.disarm()
    }

    /// Pictures come, one every two seconds.
    private func pictures(_ rig: Rig, for seconds: Int) {
        for _ in 0..<(seconds / 2) {
            rig.clock.now += 2
            pictures(rig)
        }
    }

    // MARK: - What ends the time without pictures tells of it (after the outside look, 2026-12-28)

    /// The pictures stop for two minutes between two looks and come back by themselves. The log has both entries, as for any outage. Red: nothing, and Home was calm.
    func testPicturesThatComeBackBeforeTheNextLookAreToldAllTheSame() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.clock.now += 20
        rig.engine.runArmedCheck()
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), [], "twenty seconds at the look, and at another: one time that is not over yet, and not two")
        rig.clock.now += 100
        pictures(rig, 5)
        XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.120"])
        pictures(rig, for: 400)
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.120"], "and no more, with pictures again")
        rig.engine.disarm()
        XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.120"])
    }

    /// You disarm a minute and a half after the last picture, before any look: the outage is in the log, before "Monitoring disarmed", and has no end. Not after 29
    /// seconds. Red: nothing.
    func testTheDisarmTellsOfPicturesThatHadStopped() throws {
        for (seconds, expected) in [(29.0, ["disarmed"]), (90.0, ["visionNoPictures", "disarmed"])] {
            let rig = try rig(threshold: 30)
            watchingWithPictures(rig)
            rig.clock.now += seconds
            rig.engine.disarm()
            let own = rig.phone.store.events.filter { !rig.before.contains($0.id) }.reversed().compactMap(\.stateChange)
            XCTAssertEqual(own.filter { $0.hasPrefix("vision") || $0 == "disarmed" }, expected, "\(seconds) seconds")
        }
    }

    /// Two times of twenty seconds, or pictures so far apart that Vision takes a new reference at each and compares nothing: told once, when they come to thirty seconds
    /// in all. Pictures that it still compares are no gap, however many. Red: nothing.
    func testShortTimesWithoutPicturesAreAddedUp() throws {
        for (apart, untilTold) in [(20.0, 2), (6.0, 5), (5.0, nil)] as [(Double, Int?)] {
            let rig = try rig(threshold: 30)
            watchingWithPictures(rig)
            for number in 1...20 {
                rig.clock.now += apart
                pictures(rig)
                let isTold = untilTold.map { number >= $0 } ?? false
                XCTAssertEqual(said(rig), isTold ? ["visionUnavailableRepeatedly"] : [], "\(apart) seconds apart, the picture after gap \(number)")
            }
            rig.engine.disarm()
        }
    }

    /// A gap with time off the screen in it has the departure's entries, and is no short one. What passed on the screen counts for an outage, on both sides of it. A guard
    /// for the first half.
    func testTimeOffTheScreenIsNoTimeWithoutPictures() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        for _ in 0..<4 {
            rig.clock.now += 10
            rig.engine.noteOutagesAppLeft()
            rig.clock.now += 600
            rig.engine.noteOutagesAppReturned()
            rig.clock.now += 10
            pictures(rig)
        }
        XCTAssertEqual(said(rig), [], "four times twenty seconds on the screen, with a departure in each")
        rig.clock.now += 20
        rig.engine.noteOutagesAppLeft()
        rig.clock.now += 600
        rig.engine.noteOutagesAppReturned()
        rig.clock.now += 20
        pictures(rig, 5)
        XCTAssertEqual(said(rig), ["visionNoPictures", "visionRestored.40"], "forty seconds on it")
        rig.engine.disarm()
    }

    /// Somebody touches the iPhone forty seconds after the last picture: the photo takes the camera, and the outage before it is told. The photo's own time is
    /// Malinois's: with the camera held for a minute, and three seconds until the first picture after it, there is none. Red: neither was told.
    func testAPhotoTellsOfWhatCameBeforeItAndNotOfItsOwnTime() throws {
        for silent in [40.0, 1.0] {
            let rig = try rig(threshold: 30)
            watchingWithPictures(rig)
            rig.clock.now += silent
            rig.phone.camera.holdStills = true
            rig.engine.handleTrip(.touch)
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 }, timeout: 3), "a photo is being taken - a control")
            XCTAssertEqual(said(rig), silent == 40 ? ["visionNoPictures"] : [], "\(silent) seconds before the photo")
            pictures(rig)   // the camera's while the photo is made, and none for a minute
            rig.clock.now += 60
            rig.engine.runArmedCheck()
            rig.phone.camera.releaseStills()
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.sessionPhase == .watching && !rig.engine.capturePipeline.isBusy }, timeout: 3), "the photo is there")
            Item290ArmedRig.pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 1)
            rig.clock.now += 3
            pictures(rig, 5)
            XCTAssertEqual(said(rig), silent == 40 ? ["visionNoPictures", "visionRestored.103"] : [], "\(silent) seconds before the photo")
            rig.engine.disarm()
        }
    }

    /// Every order of a photo with the time around it: none or forty seconds without a picture before it, pictures or none while it is taken, and then the first picture
    /// soon, the look, or the disarm. The forty seconds are told, once, and nothing that is Malinois's own ever is. Red: the forty seconds were not.
    func testAPhotoInEveryOrder() throws {
        for silent in [false, true] {
            for during in [false, true] {
                for after in ["a picture", "the look, then a picture", "the disarm"] {
                    let what = "silent before: \(silent), pictures during it: \(during), then \(after)"
                    let rig = try rig(threshold: 30)
                    watchingWithPictures(rig)
                    if silent { rig.clock.now += 40 }
                    rig.phone.camera.holdStills = true
                    rig.engine.handleTrip(.touch)
                    XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 }, timeout: 3), "a photo is being taken - a control, \(what)")
                    if during { pictures(rig) }
                    rig.clock.now += 45
                    rig.phone.camera.releaseStills()
                    XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.sessionPhase == .watching && !rig.engine.capturePipeline.isBusy }, timeout: 3),
                                  "it is there, \(what)")
                    Item290ArmedRig.pump(until: { silent || rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 1)
                    rig.clock.now += 10
                    if after.hasPrefix("the look") { rig.engine.runArmedCheck() }
                    if after != "the disarm" { pictures(rig, 5) }
                    let expected = silent ? ["visionNoPictures"] + (after == "the disarm" ? [] : ["visionRestored.95"]) : []
                    XCTAssertEqual(said(rig), expected, what)
                    rig.engine.disarm()
                    XCTAssertEqual(said(rig), expected, "nor does the disarm add anything, \(what)")
                }
            }
        }
    }

    /// A picture that the camera handed over before the disarm, and that Malinois gets after it, writes nothing; nor does it begin a count for the next armed session, which
    /// has its own. A guard.
    func testALatePictureAfterTheDisarmSaysNothing() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.clock.now += 20
        rig.engine.disarm()
        rig.clock.now += 40
        pictures(rig, 5, takenAt: rig.clock.now - 45)
        pictures(rig, 5)
        XCTAssertEqual(said(rig), [], "disarmed")
        rig.clock.now += 600
        watchingWithPictures(rig)
        rig.clock.now += 20
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), [], "the next armed session begins anew")
        rig.engine.disarm()
        XCTAssertEqual(said(rig), [])
    }

    /// Malinois starts the camera again, as after a siren, forty seconds after the last picture: the outage is told. A start that itself takes twenty seconds is
    /// Malinois's own, though a picture from before it comes late, and three of them are no short stops. Red: the first was not told.
    func testAStartOfTheCameraTellsOfWhatCameBeforeItAndNotOfItsOwnTime() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        for _ in 0..<3 {
            rig.phone.camera.holdNextWarmUp = true
            rig.engine.warmActiveCamera()
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.heldWarmUps == 1 }, timeout: 2), "it is being started - a control")
            rig.engine.handleVisionPicture(takenAt: rig.clock.now)
            rig.clock.now += 20
            rig.phone.camera.releaseHeldWarmUp()
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 2), "it runs - a control")
            rig.clock.now += 2
            pictures(rig, 5)
        }
        XCTAssertEqual(said(rig), [], "three slow starts")
        rig.clock.now += 40
        rig.engine.warmActiveCamera()
        XCTAssertEqual(said(rig), ["visionNoPictures"])
        rig.engine.disarm()
    }

    /// iOS takes the camera forty seconds after the last picture, or the cable slips out under Auto: one outage, with the cause and the time that it had first. Red: the
    /// forty seconds were nowhere.
    func testWhatTakesTheCameraTellsOfWhatCameBeforeIt() throws {
        for byTheCable in [false, true] {
            let rig = try rig(threshold: 30) { if byTheCable { $0.cameraReadiness = .auto } }
            watchingWithPictures(rig)
            rig.clock.now += 40
            if byTheCable { unplug(rig) } else { rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
            XCTAssertEqual(said(rig), ["visionNoPictures"], "by the cable: \(byTheCable)")
            rig.engine.disarm()
        }
    }

    /// iOS takes the camera for twenty seconds: one short stop, and the time without pictures is not counted beside it. With a second one the entry comes. A guard.
    func testAnInterruptionIsNotCountedTwice() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        for number in 1...2 {
            rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp))
            rig.clock.now += 20
            pictures(rig, 5)
            XCTAssertEqual(said(rig), number == 1 ? [] : ["visionUnavailableRepeatedly"], "interruption \(number)")
            pictures(rig, for: 60)
        }
        rig.engine.disarm()
    }

    /// The camera failed a photo that may still be tried again, for up to two minutes, and gives no pictures: that photo doesn't hold the outage back. Red: it did.
    func testAPhotoStillToBeTriedAgainHidesNothing() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.engine.tripResponder.captureRetry = .init(eventID: UUID(), camera: .front, failedAt: .now, session: rig.engine.tripResponder.armSession, interruptionEnded: false)
        rig.clock.now += 45
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionNoPictures"])
        rig.engine.disarm()
    }

    // MARK: - One moment from which the next picture is expected (after both looks at these cures, 2026-12-28)

    /// The camera is asked for once more, as where monitoring begins. A picture of its last start still comes, and then neither the start answers nor does another picture
    /// come. Red: that picture ended the wait for the camera and began no other, so the night had no word of it.
    func testAPictureWhileTheCameraIsAskedForHidesNothing() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.phone.camera.holdNextWarmUp = true
        rig.engine.warmActiveCamera()
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.heldWarmUps == 1 }, timeout: 2), "it is being started - a control")
        rig.clock.now += 0.5
        pictures(rig)
        rig.clock.now += 31
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig).count, 1, "\(said(rig))")
        rig.engine.disarm()
        XCTAssertEqual(said(rig).count, 1, "once: \(said(rig))")
        rig.phone.camera.releaseHeldWarmUp()
    }

    /// No picture for forty seconds, and Malinois leaves the screen before anything has asked. Off it iOS takes the camera for a reason of its own, or the camera stands down
    /// on battery. Back again, the forty seconds are told, once; twenty are not. After two, what iOS did off the screen is no reason for what is missing on it. Red: the
    /// change to battery took the forty away.
    func testWhatHappensToTheCameraOffTheScreenHidesNothing() throws {
        for (byTheCable, silent) in [(false, 40.0), (true, 40), (true, 20), (false, 2)] {
            let what = "by the cable: \(byTheCable), \(silent) seconds"
            let rig = try rig(threshold: 30) { if byTheCable { $0.cameraReadiness = .auto } }
            watchingWithPictures(rig)
            rig.clock.now += silent
            rig.engine.noteOutagesAppLeft()
            if byTheCable { unplug(rig) } else { rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
            rig.clock.now += 600
            XCTAssertEqual(said(rig), [], "nothing off the screen, \(what)")
            rig.engine.noteOutagesAppReturned()
            XCTAssertEqual(said(rig), silent == 40 ? ["visionNoPictures"] : [], what)
            if silent == 2 { rig.clock.now += 28 }
            rig.engine.disarm()
            XCTAssertEqual(said(rig), silent == 20 ? [] : ["visionNoPictures"], "once, \(what)")
        }
    }

    /// The cable slips out, and the camera stands down on battery.
    private func unplug(_ rig: Rig, line: UInt = #line) {
        let before = rig.phone.camera.shutDowns
        rig.engine.chargingForTesting = false
        rig.engine.handleBatteryStateChange(charging: false)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.shutDowns > before }, timeout: 3), "it stands down - a control", line: line)
    }

    /// The camera gives no picture for twenty seconds, from its start on or in the night, and then iOS takes it, or the cable slips out. It is one time without pictures:
    /// thirty seconds after its beginning it is told, with the cause that it had first. Red: the thirty seconds began anew, and forty in one could pass without a word.
    func testWhatTakesTheCameraInASilenceBeginsNoNewOne() throws {
        for byTheCable in [false, true] {
            for hadPictures in [false, true] {
                let what = "by the cable: \(byTheCable), pictures before: \(hadPictures)"
                let rig = try rig(threshold: 30) { if byTheCable { $0.cameraReadiness = .auto } }
                Item290ArmedRig.arm(rig.phone)
                XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 2), "it runs - a control, \(what)")
                if hadPictures { pictures(rig, 5) }
                rig.clock.now += 20
                if byTheCable { unplug(rig) } else { rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp)) }
                rig.clock.now += 9
                rig.engine.runArmedCheck()
                XCTAssertEqual(said(rig), [], "29 seconds, \(what)")
                rig.clock.now += 1
                rig.engine.runArmedCheck()
                XCTAssertEqual(said(rig), ["visionNoPictures"], "30 seconds, \(what)")
                rig.engine.disarm()
            }
        }
    }

    /// Malinois asks for the camera twenty-nine seconds after the last picture, as for the other lens, and half a second later one of its last start comes. The timer that was
    /// set for the first silence then asks how much is left of this one, and sets itself again. If the start never answers, that is told once. Red: the timer said at once
    /// that the camera had not started.
    func testTheTimerAsksHowMuchIsLeft() throws {
        let rig = try rig(threshold: 0.3)
        watchingWithPictures(rig)
        wait(0.4)   // the timer of the start has run out, with pictures since
        rig.clock.now += 29
        rig.phone.camera.holdNextWarmUp = true
        rig.engine.warmActiveCamera()
        rig.clock.now += 0.5
        pictures(rig)
        wait(0.6)
        XCTAssertEqual(said(rig), [], "half a second after a picture")
        let next = try XCTUnwrap(rig.engine.outages.visionTimer)
        XCTAssertEqual(next.fireDate.timeIntervalSinceNow, 30, accuracy: 2, "set again, for what is left")
        rig.clock.now += 30
        next.fire()
        XCTAssertEqual(said(rig), ["visionNotStarted"], "30 seconds after it")
        wait(0.4)
        XCTAssertEqual(said(rig), ["visionNotStarted"], "once")
        rig.phone.camera.releaseHeldWarmUp()
        rig.engine.disarm()
    }

    /// The camera's first picture comes just after the thirty seconds, and Malinois hears of it before its own timer. It is told all the same. Red: that picture ended
    /// the wait, and nobody asked how long it had been.
    func testAFirstPictureAfterThirtySecondsDoesNotHideThem() throws {
        for (taken, expected) in [(29.9, []), (30.1, ["visionNoPictures", "visionRestored.30"])] {
            let rig = try rig(threshold: 30)
            Item290ArmedRig.arm(rig.phone)
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 2), "it runs - a control")
            let start = rig.clock.now
            rig.clock.now += 30.1
            pictures(rig, 5, takenAt: start + taken)
            XCTAssertEqual(said(rig), expected, "taken after \(taken) seconds")
            rig.engine.disarm()
        }
    }

    /// A picture from before a departure reaches Malinois only after the return. The time off the screen is no time without pictures. Red: ten minutes were told.
    func testALatePictureFromBeforeADepartureCountsNoTimeOffTheScreen() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        let last = rig.clock.now
        rig.clock.now += 2
        rig.engine.noteOutagesAppLeft()
        rig.clock.now += 600
        rig.engine.noteOutagesAppReturned()
        pictures(rig, takenAt: last + 1)
        rig.clock.now += 1
        pictures(rig, 5)
        XCTAssertEqual(said(rig), [])
        rig.engine.disarm()
    }

    /// No picture for forty seconds, and nothing has asked yet, as somebody touches the iPhone. The event carries no readings of Vision's, which would be from before
    /// those. After a second without one it does. Red: it carried the old ones.
    func testAnEventAfterASilenceCarriesNoOldReadings() throws {
        for (silent, isOut) in [(1.0, false), (40, true)] {
            let rig = try rig(threshold: 30)
            watchingWithPictures(rig)
            rig.clock.now += silent
            XCTAssertEqual(rig.engine.tripRecentTrace(for: .vision)?.isEmpty, isOut, "\(silent) seconds")
            rig.engine.disarm()
        }
    }

    /// Each place in the engine that has something to tell Vision's watch tells it, by what the watch then holds. What follows what is in `Item290PicturesOrderTests`; a
    /// photo that keeps the camera is in `Item265TripwireOutageTests`.
    func testEachPlaceInTheEngineTellsTheWatch() throws {
        let rig = try rig(threshold: 30) { $0.cameraReadiness = .auto }
        var watch: VisionWatch { rig.engine.outages.vision }
        func wait(_ what: String, line: UInt = #line, until condition: () -> Bool) {
            XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 3), "\(what): \(watch.state)", line: line)
        }
        Item290ArmedRig.arm(rig.phone)
        wait("asked for as monitoring begins, and it runs") { watch.wait?.cause == .noPictures }
        rig.clock.now += 1
        pictures(rig, 5)
        XCTAssertEqual(watch.wait?.since, rig.clock.now, "a picture")
        XCTAssertTrue(watch.hasCompared, "a comparison")
        rig.phone.camera.holdNextWarmUp = true
        rig.engine.warmActiveCamera()
        XCTAssertEqual(watch.wait?.cause, .notStarted, "a request")
        wait("held - a control") { rig.phone.camera.heldWarmUps == 1 }
        rig.phone.camera.releaseHeldWarmUp()
        wait("it runs") { watch.wait?.cause == .noPictures }
        pictures(rig)
        rig.phone.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        wait("a photo - a control") { rig.phone.camera.stills.count == 1 }
        XCTAssertEqual(watch.state, .paused, "a photo has the camera")
        rig.clock.now += 5
        rig.phone.camera.releaseStills()
        wait("it is there - a control") { !rig.engine.capturePipeline.isBusy }
        XCTAssertEqual(watch.wait?.since, rig.clock.now, "the photo lets it go")
        wait("and runs again") { rig.engine.sessionPhase == .watching && watch.wait?.cause == .noPictures }
        pictures(rig)
        rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertEqual(watch.wait?.cause, .interrupted, "iOS takes it")
        pictures(rig)
        rig.engine.noteOutagesAppLeft()
        rig.clock.now += 100
        rig.engine.noteOutagesAppReturned()
        XCTAssertEqual(watch.timeLeft(at: rig.clock.now), 30, "off the screen, and back")
        rig.engine.chargingForTesting = false
        rig.engine.handleBatteryStateChange(charging: false)
        wait("the change to battery") { watch.wait?.cause == .stoodDown }
        XCTAssertEqual(said(rig), [], "nothing yet")
        rig.clock.now += 31
        rig.engine.runArmedCheck()
        XCTAssertEqual(said(rig), ["visionStoodDown"], "the look")
        rig.engine.disarm()
    }

    /// Right after a photo Vision waits for the camera's first picture. An event of that moment carries Vision's last readings, as before: it is not out yet. A guard.
    func testAnEventInTheWaitCarriesVisionsReadings() throws {
        let rig = try rig(threshold: 30)
        watchingWithPictures(rig)
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.stills.count == 1 && rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 3),
                      "after a photo the camera runs again - a control")
        XCTAssertFalse(rig.engine.tripRecentTrace(for: .vision)?.isEmpty ?? true, "\(String(describing: rig.engine.outages.visionStop?.kind))")
        rig.phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertEqual(rig.engine.tripRecentTrace(for: .vision), [], "iOS has the camera: Vision is out - a control")
        rig.engine.disarm()
    }

    /// A picture that the camera handed over before it was asked for anew says nothing of the new start. Red: no entry.
    func testAPictureFromBeforeTheStartEndsNoWait() throws {
        let rig = try rig(threshold: 0.5)
        Item290ArmedRig.arm(rig.phone)
        pictures(rig, 3, takenAt: rig.clock.now - 1)
        Item290ArmedRig.pump(until: { !self.said(rig).isEmpty }, timeout: 2)
        XCTAssertEqual(said(rig), ["visionNoPictures"])
        rig.engine.disarm()
    }

    /// What takes the camera away in the wait has an entry of its own cause: iOS, or the change to battery. A guard.
    func testWhatTakesTheCameraInTheWaitHasItsOwnEntry() throws {
        let held = try rig(threshold: 0.6)
        Item290ArmedRig.arm(held.phone)
        held.phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        Item290ArmedRig.pump(until: { !self.said(held).isEmpty }, timeout: 2)
        wait(0.3)
        XCTAssertEqual(said(held), ["visionInterrupted"])
        held.engine.disarm()
        let unplugged = try rig(threshold: 0.6) { $0.cameraReadiness = .auto }
        Item290ArmedRig.arm(unplugged.phone)
        unplugged.engine.chargingForTesting = false
        unplugged.engine.handleBatteryStateChange(charging: false)
        Item290ArmedRig.pump(until: { !self.said(unplugged).isEmpty }, timeout: 3)
        wait(0.3)
        XCTAssertEqual(said(unplugged), ["visionStoodDown"])
        unplugged.engine.disarm()
    }

    /// A photo on battery, or with Vision off, begins no wait as it lets the camera go: Vision doesn't need it. A guard.
    func testAPhotoOnBatteryWaitsForNoPicture() throws {
        for visionIsOff in [false, true] {
            let rig = try rig(threshold: 30) { if visionIsOff { $0.enabledSensors.remove(.vision) } else { $0.cameraReadiness = .auto } }
            rig.engine.chargingForTesting = visionIsOff
            Item290ArmedRig.arm(rig.phone)
            rig.engine.captureTakesTheCamera()
            rig.engine.noteThatACaptureLetTheCameraGo()
            XCTAssertEqual(rig.engine.outages.vision.state, .paused, "Vision is off: \(visionIsOff)")
            rig.engine.disarm()
        }
    }

    /// Where Vision has no camera, or is off, no picture is waited for. A guard.
    func testNoPictureIsWaitedForWithoutACameraForVision() throws {
        let configurations: [(AppSettings) -> Void] = [{ $0.cameraReadiness = .batterySaver }, { $0.enabledSensors.remove(.vision) }, { $0.enabledSensors.remove(.camera) }]
        for (number, configure) in configurations.enumerated() {
            let rig = try rig(threshold: 0.2, configure)
            Item290ArmedRig.arm(rig.phone)
            wait(0.5)
            rig.clock.now += 400
            rig.engine.runArmedCheck()
            XCTAssertEqual(said(rig), [], "\(number)")
            rig.engine.disarm()
        }
    }

    /// The camera starts late, after the arming screen has said that it is unavailable: once it runs, that line goes, and whether Vision's connection works is asked
    /// again. Red: the line stayed, and a refused connection was never told.
    func testACameraThatStartsLateTakesItsWarningBack() throws {
        let rig = try rig(threshold: 30, tap: nil, startsWithin: 0.2) { $0.gracePeriodSeconds = 60 }
        rig.phone.camera.warmUpDelay = 1.2
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.cameraNotice == MonitoringEngine.warmUpFailedNotice }, timeout: 1), "too late - a control")
        XCTAssertFalse(rig.engine.visionTapUnavailable, "not known yet - a control")
        rig.phone.camera.visionTapActive = false
        XCTAssertTrue(Item290ArmedRig.pump(until: { rig.phone.camera.running }, timeout: 3), "it runs after all - a control")
        Item290ArmedRig.pump(until: { rig.engine.cameraNotice == nil && rig.engine.visionTapUnavailable }, timeout: 1)
        XCTAssertNil(rig.engine.cameraNotice, "it runs")
        XCTAssertTrue(rig.engine.visionTapUnavailable, "and gives Vision nothing")
        rig.engine.cancelArming()
    }

    /// The line that stood there before is back: that "Both" records the front camera alone on this iPhone, or that a capture could not be saved, to which the start's own
    /// line had been added. Red: the first went with it, or the second kept an untrue half.
    func testTheLineThatStoodBeforeALateStartIsBack() throws {
        for added in [nil, "A capture could not be saved - see the event for details."] as [String?] {
            let rig = try rig(threshold: 30, startsWithin: 0.3) {
                $0.gracePeriodSeconds = 60
                $0.cameraPosition = .both
            }
            rig.phone.camera.warmUpDelay = 1.2
            rig.engine.beginArming()
            rig.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(rig.engine.cameraNotice, MonitoringEngine.bothUnsupportedNotice, "a control")
            if let added { rig.engine.tripSetCameraNotice(added) }
            let before = rig.engine.cameraNotice
            XCTAssertTrue(Item290ArmedRig.pump(until: { rig.engine.cameraNotice?.hasSuffix(MonitoringEngine.warmUpFailedNotice) == true }, timeout: 1.5),
                          "too late - a control")
            Item290ArmedRig.pump(until: { rig.engine.cameraNotice == before }, timeout: 3)
            XCTAssertEqual(rig.engine.cameraNotice, before)
            rig.engine.cancelArming()
        }
    }
}
