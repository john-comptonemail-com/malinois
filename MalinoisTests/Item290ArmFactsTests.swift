//
//  Item290ArmFactsTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's rows 12 and 28 (words.html, 4 to 6 and 19; approved by the developer, 2026-12-24): what didn't work as an armed session began stands in
//  its "armed" entry, and a volume that went down while armed is told from one that was low from the start. Here: what is collected at that moment, the words, and
//  Home. Written before them, red at that commit unless marked a guard.
//

import AVFoundation
import XCTest
@testable import Malinois

@MainActor
final class Item290ArmFactsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ArmFacts")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let speaker = SirenOutput(port: .builtInSpeaker, name: "Speaker"), headphones = SirenOutput(port: .bluetoothA2DP, name: "AirPods")

    // MARK: - What is collected

    /// An armed phone with these tripwires, Sound's microphone giving `level`: -160 is a recorder's "no data".
    private func armed(_ sensors: Set<SensorType>, level: Double = -50, charging: Bool = true, camera: FakeCamera = FakeCamera(), byItself: Bool = false,
                       _ configure: (AppSettings) -> Void = { _ in }, before: (Item265ArmingPhone) -> Void = { _ in }) throws -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone(camera: camera) {
            $0.enabledSensors = sensors
            $0.cameraReadiness = .auto
            configure($0)
        }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        audio.recorderStartForTesting = { (true, true) }
        audio.recordingForTesting = { true }
        audio.currentLevelForTesting = { level }
        audio.deactivateAudioSessionForTesting = {}
        phone.engine.chargingForTesting = charging
        phone.engine.siren.outputsForTesting = [Self.speaker]
        before(phone)
        if byItself {
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            phone.engine.performRecoveryReArm()
            XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "armed again - a control")
        } else {
            Item265ArmingRig.arm(phone)
        }
        return phone
    }

    /// Sound was on, and its microphone gave only its floor while it calibrated. A quiet room is no such thing, nor is a silent microphone with Sound off. Red:
    /// nothing is collected.
    func testASilentCalibrationIsCollected() throws {
        for (sensors, level, silent) in [([.touch, .audio], -160.0, true), ([.touch, .audio], -159, false), ([.touch], -160, false)] as [(Set<SensorType>, Double, Bool)] {
            let phone = try armed(sensors, level: level)
            XCTAssertEqual(phone.engine.armFacts.soundHadNoReadings, silent, "\(sensors), \(level)")
            phone.engine.disarm()
        }
        let phone = try armed([.touch, .audio], level: -160)
        phone.engine.disarm()
        phone.settings.enabledSensors.remove(.audio)
        Item265ArmingRig.arm(phone)
        XCTAssertFalse(phone.engine.armFacts.soundHadNoReadings, "what an earlier arm's calibration got is no longer asked, with Sound off")
        phone.engine.disarm()
    }

    /// Vision was on and had no camera, in the four ways that the arming list knows. Not where it has one, though iOS keeps the pictures from it, which has an
    /// entry of its own; nor with Vision off. Red: nothing is collected.
    func testVisionWithoutACameraIsCollected() throws {
        let seeing: Set<SensorType> = [.touch, .camera, .vision]
        func without(_ sensors: Set<SensorType>, charging: Bool = true, allowed: Bool = true, tap: Bool? = true, _ readiness: CameraReadiness = .auto) throws -> Bool {
            let camera = FakeCamera()
            camera.videoPermission = allowed ? .authorized : .denied
            camera.visionTapActive = tap
            let phone = try armed(sensors, charging: charging, camera: camera) { $0.cameraReadiness = readiness }
            defer { phone.engine.disarm() }
            return phone.engine.armFacts.visionHadNoCamera
        }
        XCTAssertTrue(try without([.touch, .vision]), "Camera is off")
        XCTAssertTrue(try without(seeing, allowed: false), "the camera is not allowed")
        XCTAssertTrue(try without(seeing, .batterySaver), "Battery saver")
        XCTAssertTrue(try without(seeing, charging: false), "Auto, on battery")
        XCTAssertFalse(try without(seeing), "Auto, on a charger")
        XCTAssertFalse(try without(seeing, charging: false, .instant), "Instant, on battery")
        XCTAssertFalse(try without(seeing, tap: false), "a camera whose pictures don't come")
        XCTAssertFalse(try without([.touch, .camera]), "Vision is off")
    }

    /// The charger is asked at that moment. The cable can slip out during the countdown, and what the engine noted of it is corrected a step later. Red: nothing is
    /// collected.
    func testTheChargerIsAskedAtThatMoment() throws {
        let phone = try armed([.touch, .camera, .vision])
        defer { phone.engine.disarm() }
        XCTAssertFalse(phone.engine.armFacts.visionHadNoCamera, "a control")
        phone.engine.chargingForTesting = false   // and no notice of it yet
        XCTAssertTrue(phone.engine.armFacts.visionHadNoCamera)
    }

    /// Malinois armed the phone again by itself, after a stop. Red: nothing is collected.
    func testWhoArmedIsCollected() throws {
        let owners = try armed([.touch])
        XCTAssertFalse(owners.engine.armFacts.armedByItself)
        owners.engine.disarm()
        let again = try armed([.touch], byItself: true)
        XCTAssertTrue(again.engine.armFacts.armedByItself)
        again.engine.disarm()
    }

    // MARK: - On the entry

    /// The first write of the entry of `kind`, as it goes to the storage and is signed there.
    @MainActor private final class FirstWrite {
        private(set) var entry: Event?
        func watch(_ store: EventStore, _ kind: String) {
            let known = Set(store.events.map(\.id))   // the phones of one test share its folder
            store.onDurableWrite = { [weak self] _, events, _ in
                if let self, self.entry == nil { self.entry = events.first { $0.stateChange == kind && !known.contains($0.id) } }
            }
        }
    }

    private func home(_ phone: Item265ArmingPhone) -> [HomeAfterDisarm.Line] { HomeAfterDisarm(of: phone.store, reArmNotice: false).lines }

    /// The entry has the facts in its first write, so its first signature has them: one that came a step later would be a second signature that says something
    /// else. Red: the entry says "Monitoring armed", and nothing more.
    func testTheEntryHasTheFactsInItsFirstWrite() throws {
        let write = FirstWrite()
        let phone = try armed([.touch, .audio, .vision], level: -160, byItself: true, before: { write.watch($0.store, "armed") })
        defer { phone.engine.disarm() }
        XCTAssertTrue(Item265ArmingRig.pump(until: { write.entry != nil }, timeout: 3), "the write - a control")
        let entry = try XCTUnwrap(write.entry)
        XCTAssertEqual([entry.soundHadNoReadings, entry.visionHadNoCamera, entry.armedByItself], [true, true, true])
        XCTAssertEqual(entry.sensorSummary, "Monitoring armed; Sound got no readings while it calibrated; Vision had no camera")
        XCTAssertEqual(entry.id, phone.engine.liveArmedSession, "the session's own entry - a control")
    }

    /// The journal has the entry before the log is saved, and it alone where that save never comes, as when Malinois is closed first: the facts are in it too. A guard.
    func testTheJournalHasTheFactsToo() throws {
        let phone = try armed([.touch, .audio, .vision], level: -160, before: { $0.store.switchesForTesting.logSaveFails = true })
        let live = try XCTUnwrap(phone.engine.liveArmedSession)
        let again = try XCTUnwrap(EventStore().events.first { $0.id == live }, "read back, from the journal alone")
        XCTAssertEqual([again.soundHadNoReadings, again.visionHadNoCamera], [true, true])
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.disarm()
    }

    /// The cable slips out while the sensors calibrate, and iOS has told of nothing yet: the entry itself says that Vision had no camera. A guard; the test above asks
    /// the facts after the arm.
    func testACableThatSlipsOutDuringTheCalibrationIsOnTheEntry() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1   // time to pull it on a busy Mac
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .camera, .vision]
            $0.cameraReadiness = .auto
        }
        phone.engine.chargingForTesting = true
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .calibrating }, timeout: 5), "it calibrates - a control")
        phone.engine.chargingForTesting = false
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control")
        XCTAssertEqual(phone.store.events.first { $0.stateChange == "armed" }?.visionHadNoCamera, true)
        phone.engine.disarm()
    }

    /// In the morning Home asks for the log where Sound had no readings that night, whoever armed; where Vision had no camera only if Malinois had armed by itself.
    /// An arm at which all worked stays quiet, and its entry has none of the facts. Red: "No events recorded while armed." after each.
    func testInTheMorningHomeAsksForTheLog() throws {
        let nights: [(what: String, sensors: Set<SensorType>, byItself: Bool, asks: Bool)] = [
            ("Sound had no readings", [.touch, .audio], false, true), ("Vision had no camera", [.touch, .vision], false, false),
            ("and Malinois armed by itself", [.touch, .vision], true, true), ("all worked", [.touch, .audio], false, false)
        ]
        for night in nights {
            let phone = try armed(night.sensors, level: night.what == "all worked" ? -50 : -160, byItself: night.byItself)
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [night.asks ? .readTheLog : .noEvents], night.what)
            if night.what == "all worked" {
                let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" })
                XCTAssertNil(entry.soundHadNoReadings ?? entry.visionHadNoCamera ?? entry.armedByItself)
            }
            phone.store.markAllSeen()   // the next one finds this one's entries read
            phone.store.drainIOForTesting()
        }
    }

    /// A call held the microphone during the calibration, and then it ended: Sound hears again, and the entry on the arm is not the last word. "Sound tripwire working
    /// again", once, also where "could not be restarted" came between. None after a calibration that heard the room. Red: the first and the last case have no end.
    func testSoundThatHearsLaterIsToldOnce() throws {
        for (what, silentFor, heard, told) in [("at once", 1.0, false, ["soundRestored"]), ("soon", 5, false, ["soundRestored"]),
                                               ("after an outage", 40, false, ["soundUnavailable", "soundRestored"]),
                                               ("a calibration that heard", 5, true, [])] {
            let microphone = Microphone(level: heard ? -50 : -160)
            let phone = try armed([.touch, .audio], before: { phone in
                let audio = phone.engine.monitorForTesting(.audio) as? AudioMonitor
                audio?.currentLevelForTesting = { microphone.level }
                audio?.uptimeForTesting = { microphone.now }
                audio?.restartForTesting = {}
            })
            let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor), look = audio.queuedMeterTickForTesting(calibration: false)
            func entries() -> [String] {
                let session = phone.store.events.filter { $0.armedSession == phone.engine.armedSessionName }
                return session.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("sound") }
            }
            microphone.level = -160
            for _ in 0..<Int(silentFor) {
                look()
                microphone.now += 1
            }
            microphone.level = -50
            look()
            microphone.now += 5
            look()
            microphone.level = -160
            look()
            microphone.now += 3
            microphone.level = -50
            look()
            XCTAssertEqual(entries(), told, what)
            phone.engine.disarm()
        }
    }

    /// The microphone as a test turns it: its level, and the clock that its readings are timed by.
    @MainActor private final class Microphone {
        var level: Double
        var now: TimeInterval = 1_000
        init(level: Double) { self.level = level }
    }

    /// Siren mode, armed at full volume, and somebody turns it down and touches nothing else: the entry says that it went down, in its first write, and Home asks
    /// for the log. One that was low from the start keeps today's words and stays quiet, also after an armed session that began loud. Red: today's words, and
    /// "No events recorded while armed."
    func testAVolumeTurnedDownWhileArmedIsTold() throws {
        for (atTheArm, went) in [(Float(1), true), (0.5, true), (0.49, false), (0.3, false)] {
            let write = FirstWrite()
            let phone = try armed([.touch], { $0.responseMode = .siren }, before: { phone in
                phone.engine.outputVolumeForTesting = { atTheArm }
                write.watch(phone.store, "volumeLow")
            })
            phone.engine.outputVolumeForTesting = { 0.2 }
            phone.engine.runArmedCheck()
            XCTAssertTrue(Item265ArmingRig.pump(until: { write.entry != nil }, timeout: 3), "the write, \(atTheArm) at the arm - a control")
            XCTAssertEqual(write.entry?.volumeWentBelowHalf, went ? true : nil, "\(atTheArm) at the arm")
            XCTAssertEqual(write.entry?.sensorSummary, went ? "Media volume went below half while armed: the siren may be hard to hear"
                           : "Media volume below half while armed: the siren may be hard to hear")
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [went ? .readTheLog : .noEvents], "\(atTheArm) at the arm")
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    /// Somebody turns the siren down during its alert. The volume is read once more as the alert ends by itself, before any five-minute look. Not at the disarm: an owner
    /// who comes back to a siren may turn it down first, and would find a doubt of their own making. Red: nothing.
    func testAVolumeTurnedDownDuringAnAlertIsToldAsItEnds() throws {
        for byTheDisarm in [false, true] {
            let phone = try armed([.touch, .motion], { $0.responseMode = .siren; $0.sirenRampUp = false })
            phone.engine.outputVolumeForTesting = { 1 }
            let before = Set(phone.store.events.map(\.id))
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.alertActive && phone.engine.siren.soundRequestsForTesting > 0 }, timeout: 3), "the siren - a control")
            phone.engine.outputVolumeForTesting = { 0.2 }
            if byTheDisarm { phone.engine.disarm() }
            XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 40), "the alert is over - a control")
            phone.engine.outputVolumeForTesting = { 1 }
            XCTAssertEqual(phone.store.events.filter { !before.contains($0.id) }.contains { $0.stateChange == "volumeLow" }, !byTheDisarm, "by the disarm: \(byTheDisarm)")
            phone.engine.disarm()
        }
    }

    /// While a clip's microphone is ready iOS names the iPhone's own receiver as the output. That is no other output: a volume that somebody turns down then went down
    /// (gemini1-118-6). Red: "below half", as if nobody could say.
    func testTheReceiverIsNoOtherOutput() throws {
        let phone = try armed([.touch], { $0.responseMode = .siren }, before: { phone in
            phone.engine.siren.outputsForTesting = [SirenOutput(port: .builtInReceiver, name: "Receiver")]
            phone.engine.outputVolumeForTesting = { 1 }
        })
        phone.engine.outputVolumeForTesting = { 0.2 }
        phone.engine.runArmedCheck()
        XCTAssertEqual(phone.store.events.first { $0.stateChange == "volumeLow" }?.volumeWentBelowHalf, true)
        phone.engine.disarm()
    }

    /// iOS keeps a volume for each output. One that was at half or more at the arm, on headphones or on the speaker, says nothing of another output's now: a low one keeps
    /// its plain words, and Home asks for the log, since nobody can say whether somebody turned it down. One that was low at the arm was low from the start:
    /// the arming list has said so, and Home stays quiet. Not with headphones at the arm (gemini1-118-5): since 1.18 the list then asks to disconnect them and says nothing of
    /// the volume (red: the morning was calm). Where iOS names no output at all, nobody can say either (red: that was the speaker).
    func testAVolumeOfAnotherOutputIsNotCompared() throws {
        let speaker = [Self.speaker], headphones = [Self.headphones]
        for (what, atTheArm, first, now, asks) in [
            ("headphones, loud at the arm, and the speaker now", Float(1), headphones, speaker, true),
            ("headphones all along, loud at the arm", 1, headphones, headphones, true),
            ("the speaker, loud at the arm, and headphones now", 1, speaker, headphones, true),
            ("the speaker, loud at the arm, and both now", 1, speaker, speaker + headphones, true),
            ("no output named at the arm, loud, and the speaker now", 0.8, [], speaker, true),
            ("the speaker, loud at the arm, and no output named now", 0.8, speaker, [], true),
            ("headphones all along, low at the arm", 0.3, headphones, headphones, true),
            ("headphones, low at the arm, and the speaker now", 0.3, headphones, speaker, true),
            ("the speaker, low at the arm, and headphones now", 0.3, speaker, headphones, false),
            ("no output named, low at the arm, and the speaker now", 0.3, [], speaker, false),
        ] {
            let phone = try armed([.touch], { $0.responseMode = .siren }, before: { phone in
                phone.engine.outputVolumeForTesting = { atTheArm }
                phone.engine.siren.outputsForTesting = first
            })
            phone.engine.siren.outputsForTesting = now
            phone.engine.outputVolumeForTesting = { 0.2 }
            phone.engine.runArmedCheck()
            let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "volumeLow" }, what)
            XCTAssertEqual(entry.sensorSummary, "Media volume below half while armed: the siren may be hard to hear", what)
            XCTAssertFalse(entry.evidenceFacts.contains { $0.key == "volumeWentBelowHalf" }, "nothing more is signed, \(what)")
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [asks ? .readTheLog : .noEvents], what)
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    /// The volume is loud in the arming list and as the countdown starts, and low as monitoring begins: headphones came in between, or somebody turned it down. Nobody was
    /// told, so Home asks for the log, whose entry keeps its plain words. So it is where Malinois armed the phone again by itself, with no list for anybody to read. Low in
    /// the list too, it stays quiet. Red: low as monitoring began was enough for that.
    func testALowVolumeThatNoListHasSaidHasHomeAsk() throws {
        for (inTheList, byItself, asks) in [(Float(0.8), false, true), (0.3, false, false), (0.3, true, true)] {
            let what = "\(inTheList) in the list, armed by itself: \(byItself)"
            let phone = try armed([.touch], byItself: byItself, { $0.responseMode = .siren }, before: { phone in
                phone.engine.outputVolumeForTesting = { [weak engine = phone.engine] in
                    engine?.state == .calibrating || engine?.sessionPhase.isLive == true ? 0.2 : inTheList
                }
            })
            phone.engine.runArmedCheck()
            let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "volumeLow" }, what)
            XCTAssertEqual(entry.sensorSummary, "Media volume below half while armed: the siren may be hard to hear", what)
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [asks ? .readTheLog : .noEvents], what)
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    /// Sound is on and its microphone isn't allowed in iOS Settings. The arming list has said so, the entry keeps its words, and Home is quiet about it in the morning, as
    /// with Vision without a camera; where Malinois armed by itself it asks for the log. A microphone that is allowed and gives nothing is another matter. Red: it asked
    /// every morning.
    func testAMicrophoneThatIsNotAllowedIsNoReasonToAsk() throws {
        for (allowed, byItself, asks) in [(false, false, false), (false, true, true), (true, false, true)] {
            let what = "allowed: \(allowed), armed by itself: \(byItself)"
            let camera = FakeCamera()
            camera.microphonePermission = allowed ? .granted : .denied   // the arming list asks there
            let phone = try armed([.touch, .audio], level: -160, camera: camera, byItself: byItself, before: { phone in
                let audio = phone.engine.monitorForTesting(.audio) as? AudioMonitor
                audio?.recorderStartForTesting = { (allowed, allowed) }
                audio?.recordingForTesting = { allowed }
            })
            let notice = phone.engine.audioNotice ?? ""
            XCTAssertEqual(notice.hasPrefix("Microphone access is denied"), !allowed, "what the arming list said: \(notice), \(what)")
            let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" }, what)
            XCTAssertEqual(entry.sensorSummary, "Monitoring armed; Sound got no readings while it calibrated", what)
            XCTAssertEqual(entry.soundWasNotAllowed, allowed ? nil : true, what)
            XCTAssertFalse(entry.evidenceFacts.contains { $0.key == "soundWasNotAllowed" }, "it is not signed, \(what)")
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [asks ? .readTheLog : .noEvents], what)
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    // MARK: - The words

    private func entry(_ kind: String = "armed", _ change: (inout Event) -> Void) -> Event {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly, stateChange: kind)
        change(&event)
        return event
    }

    private enum Motion: CaseIterable { case works, gotNone, gotTooFew, lessSensitive }

    private func filled(_ motion: Motion, sound: Bool, vision: Bool, byItself: Bool = false) -> Event {
        var facts = ArmFacts()
        facts.motionBar = switch motion {
        case .works: (microG: 0, sensitivity: .medium, readings: nil)
        case .gotNone: (microG: nil, sensitivity: .medium, readings: 0)
        case .gotTooFew: (microG: nil, sensitivity: .medium, readings: 3)
        case .lessSensitive: (microG: 900_000, sensitivity: .medium, readings: nil)
        }
        (facts.soundHadNoReadings, facts.visionHadNoCamera, facts.armedByItself) = (sound, vision, byItself)
        return entry { facts.fill(&$0) }
    }

    /// The approved words, whole. Each tripwire has its part, in one order, and none hides another; only Motion and Sound that both got nothing at all share one.
    /// Red: Motion's alone.
    func testTheEntrySaysEachThatDidNotWork() {
        let sound = "Sound got no readings while it calibrated", vision = "Vision had no camera"
        let motion: [Motion: String] = [.gotNone: "Motion got no readings while it calibrated", .gotTooFew: "Motion got too few readings while it calibrated",
                                        .lessSensitive: "Motion less sensitive: the phone was moving while it calibrated"]
        XCTAssertEqual(filled(.works, sound: false, vision: false).sensorSummary, "Monitoring armed")
        XCTAssertEqual(filled(.works, sound: true, vision: false).sensorSummary, "Monitoring armed; Sound got no readings while it calibrated")
        XCTAssertEqual(filled(.works, sound: false, vision: true).sensorSummary, "Monitoring armed; Vision had no camera")
        XCTAssertEqual(filled(.works, sound: true, vision: true).sensorSummary, "Monitoring armed; \(sound); \(vision)")
        XCTAssertEqual(filled(.gotNone, sound: true, vision: true).sensorSummary,
                       "Monitoring armed; Motion and Sound got no readings while it calibrated; Vision had no camera")
        XCTAssertEqual(filled(.gotNone, sound: true, vision: false).sensorSummary, "Monitoring armed; Motion and Sound got no readings while it calibrated")
        for (kind, its) in motion {
            XCTAssertEqual(filled(kind, sound: false, vision: false).sensorSummary, "Monitoring armed; " + its, "as before - a control")
            XCTAssertEqual(filled(kind, sound: false, vision: true).sensorSummary, "Monitoring armed; \(its); \(vision)")
            guard kind != .gotNone else { continue }
            XCTAssertEqual(filled(kind, sound: true, vision: false).sensorSummary, "Monitoring armed; \(its); \(sound)")
            XCTAssertEqual(filled(kind, sound: true, vision: true).sensorSummary, "Monitoring armed; \(its); \(sound); \(vision)")
        }
        XCTAssertEqual(filled(.works, sound: false, vision: false, byItself: true).sensorSummary, "Monitoring armed", "who armed is no part of the words")
    }

    /// Such an entry is shown whole in the log, at every text size: what matters stands at its end. An ordinary one as before. Red: cut.
    func testTheLongerEntriesAreShownWhole() {
        XCTAssertFalse(RecordRules.isShownWhole(filled(.works, sound: false, vision: false, byItself: true)), "a control")
        XCTAssertTrue(RecordRules.isShownWhole(filled(.works, sound: true, vision: false)))
        XCTAssertTrue(RecordRules.isShownWhole(filled(.works, sound: false, vision: true)))
        XCTAssertFalse(RecordRules.isShownWhole(entry("volumeLow") { _ in }), "a control")
        XCTAssertTrue(RecordRules.isShownWhole(entry("volumeLow") { $0.volumeWentBelowHalf = true }))
    }

    /// Only what is so is put on the entry: a fact that is false would be signed as one more, and say nothing. Red: nothing is put on it.
    func testOnlyWhatIsSoIsPutOnTheEntry() {
        let all = filled(.gotNone, sound: true, vision: true, byItself: true)
        XCTAssertEqual([all.soundHadNoReadings, all.visionHadNoCamera, all.armedByItself], [true, true, true])
        XCTAssertEqual([all.motionSensitivity, all.motionReadings.map(String.init), all.motionJoltBarMicroG.map(String.init)], ["medium", "0", nil])
        let none = filled(.works, sound: false, vision: false)
        XCTAssertEqual([none.soundHadNoReadings, none.visionHadNoCamera, none.armedByItself], [nil, nil, nil])
        XCTAssertEqual(none.motionJoltBarMicroG, 0)
    }

    /// The volume was at half or more at the arm, and somebody turned it down: one word tells it from one that was low from the start. The facts are this
    /// iPhone's: another device's copy has today's words, whatever it carries. Red: the same words for both.
    func testAVolumeThatWentDownIsToldFromALowOne() {
        XCTAssertEqual(entry("volumeLow") { _ in }.sensorSummary, "Media volume below half while armed: the siren may be hard to hear", "a control")
        let down = entry("volumeLow") { $0.volumeWentBelowHalf = true }
        XCTAssertEqual(down.sensorSummary, "Media volume went below half while armed: the siren may be hard to hear")
        var copy = down
        copy.sourceDevice = "iPad mini"
        XCTAssertEqual(copy.sensorSummary, "Media volume below half while armed: the siren may be hard to hear")
        var armed = filled(.works, sound: true, vision: true)
        armed.sourceDevice = "iPad mini"
        XCTAssertEqual(armed.sensorSummary, "Monitoring armed")
    }

    // MARK: - Home

    /// Home asks for the log after a night in which Sound had no readings, at every arm; after one in which Vision had no camera only where Malinois armed the
    /// phone by itself: at the owner's own arm the list has said so, and a line that comes every morning is soon not read any more (ruled, 2026-12-24). And
    /// where the volume went down; one that was low from the start stays quiet. Red for the last, and for Vision at the owner's own arm, where it asked.
    func testHomeAsksForTheLog() {
        XCTAssertEqual(HomeAfterDisarm.place(of: filled(.works, sound: true, vision: false)), .readTheLog)
        XCTAssertEqual(HomeAfterDisarm.place(of: filled(.works, sound: false, vision: true)), .quiet)
        XCTAssertEqual(HomeAfterDisarm.place(of: filled(.works, sound: false, vision: true, byItself: true)), .readTheLog)
        XCTAssertEqual(HomeAfterDisarm.place(of: filled(.works, sound: false, vision: false, byItself: true)), .quiet)
        XCTAssertEqual(HomeAfterDisarm.place(of: filled(.gotNone, sound: false, vision: true)), .readTheLog, "for Motion")
        XCTAssertEqual(HomeAfterDisarm.place(of: entry("volumeLow") { _ in }), .quiet)
        XCTAssertEqual(HomeAfterDisarm.place(of: entry("volumeLow") { $0.volumeWentBelowHalf = true }), .readTheLog)
    }
}
