//
//  Item108ReviewTests.swift
//  MalinoisTests
//
//  BACKLOG 108: two adversarial reviews of 1.6 (64) (2026-10-13), each finding checked against the
//  code; the owner's rulings the same day. The confirmed defects, the app-text corrections and the
//  owner's decisions 2A and 3, for build 65:
//  - SE-01: a microphone that failed to restart read as silence, which sank the Sound baseline, so
//    the unchanged room tripped a false Sound event when it came back (calibration likewise).
//  - CE-01: late camera evidence was stored on its event, but no upload was started.
//  - CE-02: a device holding an event's front-camera copy refused the copy that adds the rear camera.
//  - CE-03: the watch remembered a relayed alert before posting it, so a failed post was never retried.
//  - F8: the torch lit before the clip storage check; orphaned pending clips were never reaped.
//  - D-07, F6, F10, 8, 2A, 3: a made-up price, the Stealth caption, a PIN pad with no way back to ✓,
//    the Pro welcome's cloud wording, a warning for an arm without Guided Access, and PIN advice. D-07's tests went with
//    the purchase screen (ADR 0128).
//  The pipeline's CE-01 and F14 tests sit in EvidenceCapturePipelineTests, beside their fake host.
//  Written before the changes, red at that commit (against compile-only stubs).
//

import XCTest
@testable import Malinois

@MainActor
final class Item108ReviewTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem108")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ relativePath: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// The source between `start` and the next `end` marker, for checks on one function.
    private func section(_ source: String, from start: String, to end: String) throws -> Substring {
        let begin = try XCTUnwrap(source.range(of: start), start)
        let rest = source[begin.upperBound...]
        let stop = rest.range(of: end)?.lowerBound ?? rest.endIndex
        return rest[..<stop]
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    // MARK: - SE-01: a microphone that is down is missing data, not silence

    /// The Sound monitor on a -50 dBFS room, ticked by hand: `level` and `recording` say what the
    /// microphone reports on each tick.
    @MainActor private final class SoundRig {
        let audio = AudioMonitor()
        var level = -50.0
        var recording = true
        var trips: [SensorType] = []
        init() {
            audio.currentLevelForTesting = { [unowned self] in level }
            audio.recordingForTesting = { [unowned self] in recording }
            audio.deactivateAudioSessionForTesting = {}
            audio.onTrip = { [unowned self] in trips.append($0) }
        }
    }

    /// A failed restart reads -160 dBFS for three seconds; the room is unchanged when the
    /// microphone returns, so nothing trips.
    func testAFailedMicrophoneRestartDoesNotTripOnTheUnchangedRoom() {
        let rig = SoundRig()
        rig.audio.start()
        let tick = rig.audio.queuedMeterTickForTesting(calibration: false)
        for _ in 0..<25 { tick() }                     // warm-up on the room, then watching
        rig.recording = false; rig.level = -160        // the rebuild failed: no recorder
        for _ in 0..<30 { tick() }
        rig.recording = true; rig.level = -50          // back, and the room is the same
        for _ in 0..<5 { tick() }
        XCTAssertEqual(rig.trips, [], "an unchanged room after a microphone outage is not a sound")
        rig.audio.stop()
    }

    /// After such an outage a real sound still trips (guards the fix: passes before and after).
    func testAfterAMicrophoneOutageARealSoundStillTrips() {
        let rig = SoundRig()
        rig.audio.start()
        let tick = rig.audio.queuedMeterTickForTesting(calibration: false)
        for _ in 0..<25 { tick() }
        rig.recording = false; rig.level = -160
        for _ in 0..<30 { tick() }
        rig.recording = true; rig.level = -20          // a door slams
        tick()
        XCTAssertEqual(rig.trips, [.audio])
        rig.audio.stop()
    }

    /// Calibration ignores samples taken while the microphone is down, so the room it learns is the
    /// room, and going live does not trip on it.
    func testCalibrationIgnoresAMicrophoneThatIsDown() {
        let rig = SoundRig()
        rig.audio.beginCalibration()
        let sample = rig.audio.queuedMeterTickForTesting(calibration: true)
        rig.recording = false; rig.level = -160
        for _ in 0..<10 { sample() }
        // A room of its own: at -50 dBFS a calibration that learned nothing reads the same (BACKLOG 290, the audit's 74).
        rig.recording = true; rig.level = -62
        for _ in 0..<5 { sample() }
        rig.audio.endCalibration()
        XCTAssertEqual(rig.audio.calibratedBaselineDB, -62, accuracy: 0.5, "the room, not the outage")
        rig.audio.start()
        let tick = rig.audio.queuedMeterTickForTesting(calibration: false)
        for _ in 0..<5 { tick() }
        XCTAssertEqual(rig.trips, [], "going live in the same room trips nothing")
        rig.audio.stop()
    }

    /// Calibrates a rig's monitor on `room`, then starts it: the tick to watch with, no warm-up left.
    private func watching(_ rig: SoundRig, room: Double) -> () -> Void {
        rig.audio.sensitivity = .medium   // trips 14 dB over its bar
        rig.audio.beginCalibration()
        let sample = rig.audio.queuedMeterTickForTesting(calibration: true)
        rig.level = room
        for _ in 0..<5 { sample() }
        rig.audio.endCalibration()
        rig.audio.start()
        return rig.audio.queuedMeterTickForTesting(calibration: false)
    }

    /// A vacuum cleaner runs through the calibration: Sound takes the room for no louder than -35 dBFS, so a voice or a door still
    /// trips it in that armed session (BACKLOG 290, the audit's 75).
    func testALoudCalibrationDoesNotMakeSoundDeaf() {
        let rig = SoundRig()
        let tick = watching(rig, room: -10)
        XCTAssertEqual(rig.audio.calibratedBaselineDB, -35, accuracy: 0.01, "its ceiling, not the vacuum cleaner")
        rig.level = -18
        tick()
        XCTAssertEqual(rig.trips, [.audio], "a sound over that")
        rig.audio.stop()
    }

    /// Steps come nearer: a noise that grows over a few tenths of a second trips Sound. The bar follows the room over seconds, not
    /// ahead of the noise (BACKLOG 290, the audit's 76).
    func testANoiseThatGrowsOverAFewReadingsTrips() {
        let rig = SoundRig()
        let tick = watching(rig, room: -50)
        for level in [-42.0, -38, -34, -30] {
            rig.level = level
            tick()
        }
        XCTAssertEqual(rig.trips, [.audio])
        rig.audio.stop()
    }

    /// Armed with a television on, which then goes off: the bar comes down with the room, and an ordinary sound as loud as the
    /// television was trips Sound (BACKLOG 290, the audit's 77).
    func testTheBarComesDownWhenTheRoomGrowsQuiet() {
        let rig = SoundRig()
        let tick = watching(rig, room: -40)
        tick()
        XCTAssertEqual(rig.trips, [], "the television itself trips nothing - a control")
        rig.level = -62
        for _ in 0..<200 { tick() }   // twenty seconds of quiet
        rig.level = -40
        tick()
        XCTAssertEqual(rig.trips, [.audio])
        rig.audio.stop()
    }

    // MARK: - CE-01: late evidence starts an upload

    private func sweepRig() async -> (engine: MonitoringEngine, store: EventStore) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        timing.sweepWaitCeiling = 0.2
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing))
        engine.simulateConnectivityForTesting(online: true)
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch sweep finds no iCloud and ends
        return (engine, store)
    }

    private func reopened() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
    }

    /// Evidence stored on an event after its capture deadline is uploaded without waiting for a
    /// relaunch, a foreground or a reconnect.
    func testLateEvidenceStartsAnUploadPass() async {
        let (engine, store) = await sweepRig()
        let late = reopened()
        store.add(late)
        var uploaded: [UUID] = []
        engine.sweepUploadForTesting = { event in uploaded.append(event.id); return (.synced, nil) }
        engine.captureEvidenceStoredLate()
        let sent = await waitUntil(timeout: 3) { uploaded.contains(late.id) }
        XCTAssertTrue(sent, "late evidence goes out at once")
    }

    /// A sweep already running chose its records before the late evidence was pending: once it
    /// ends, the late evidence gets a pass of its own.
    func testLateEvidenceDuringARunningSweepGetsAPassOfItsOwn() async {
        let (engine, store) = await sweepRig()
        let early = Event(startDate: Date().addingTimeInterval(-60), endDate: Date().addingTimeInterval(-60),
                          triggeredSensors: [.touch], cloudSyncState: .localOnly)
        store.add(early)
        var release = false
        var uploaded: [UUID] = []
        engine.sweepUploadForTesting = { event in
            while !release { try? await Task.sleep(nanoseconds: 10_000_000) }
            uploaded.append(event.id)
            return (.synced, nil)
        }
        let sweep = Task { await engine.retryPendingSync() }
        await waitUntil(timeout: 2) { engine.pendingSweepActive }
        let late = reopened()
        store.add(late)
        engine.captureEvidenceStoredLate()
        release = true
        await sweep.value
        let sent = await waitUntil(timeout: 5) { uploaded.contains(late.id) }
        XCTAssertTrue(sent, "the late evidence is not left for the next launch")
    }

    // MARK: - CE-02: the second camera's evidence is a new revision

    private func capture(id: UUID = UUID(), front: Bool, rear: Bool, owner: Bool = false,
                         mirrorOf device: String? = nil) -> Event {
        // A decoded mirror holds no file of its own: its media names stay nil, its thumbnail and
        // revision come from the record.
        let local = device == nil
        var event = Event(id: id, startDate: Date(timeIntervalSince1970: 1_700_000_000),
                          endDate: Date(timeIntervalSince1970: 1_700_000_005), triggeredSensors: [.motion],
                          mediaFilename: front && local ? "front.jpg" : nil,
                          secondaryMediaFilename: rear && local ? "rear.jpg" : nil,
                          thumbnailData: front ? Data([0xFF]) : nil,
                          ownerAttributed: owner ? true : nil, sourceDevice: device)
        if !local {
            let sender = capture(front: front, rear: rear, owner: owner)
            event.cloudRevision = CloudExfiltrator.metaRevision(for: sender)
        }
        return event
    }

    /// The rear camera's evidence, which can arrive after the front's, raises the revision.
    func testTheSecondCamerasEvidenceRaisesTheRevision() {
        XCTAssertEqual(CloudExfiltrator.metaRevision(for: capture(front: true, rear: false)), 2)
        XCTAssertEqual(CloudExfiltrator.metaRevision(for: capture(front: true, rear: true)), 3)
        XCTAssertEqual(CloudExfiltrator.metaRevision(for: capture(front: true, rear: true, owner: true)), 4)
        XCTAssertFalse(CloudExfiltrator.mayWrite(revision: CloudExfiltrator.metaRevision(for: capture(front: true, rear: false)),
                                                 alreadySubmitted: CloudExfiltrator.metaRevision(for: capture(front: true, rear: true))),
                       "a stale front-only write cannot replace the record with both cameras")
    }

    /// A device holding the front-only copy takes the copy that adds the rear camera.
    func testAMirrorTakesTheCopyThatAddsTheRearCamera() {
        let id = UUID()
        let held = capture(id: id, front: true, rear: false, mirrorOf: "iPad mini")
        let richer = capture(id: id, front: true, rear: true, mirrorOf: "iPad mini")
        XCTAssertTrue(EventStore.supersedes(incoming: richer, existing: held))
        XCTAssertFalse(EventStore.supersedes(incoming: held, existing: richer), "and never goes back")
    }

    // MARK: - CE-03: the watch remembers only what it showed

    /// A relayed alert is remembered once posted; one that failed to post can be tried again; a
    /// copy arriving while the first is still being posted is not posted twice.
    func testTheWatchRemembersAnAlertOnlyOnceItIsShown() {
        var ledger = WatchAlertStatus.RelayLedger()
        XCTAssertTrue(ledger.begin("a"))
        XCTAssertFalse(ledger.begin("a"), "a copy arriving mid-post waits for the first")
        ledger.finish("a", posted: false)
        XCTAssertFalse(ledger.shown.contains("a"), "a failed post is not remembered")
        XCTAssertTrue(ledger.begin("a"), "so a later copy can try again")
        ledger.finish("a", posted: true)
        XCTAssertEqual(ledger.shown, ["a"])
        XCTAssertFalse(ledger.begin("a"), "once shown, never again")
        var full = WatchAlertStatus.RelayLedger(shown: (0..<WatchAlertStatus.rememberedRelayLimit).map { "id\($0)" })
        XCTAssertTrue(full.begin("new"))
        full.finish("new", posted: true)
        XCTAssertEqual(full.shown.count, WatchAlertStatus.rememberedRelayLimit, "still bounded")
        XCTAssertEqual(full.shown.last, "new")
    }

    // The watch posts first and records only what was posted: since 1.8 (73) the inbox does both
    // and is run for real (Item134WatchSummaryTests.testAFailedPostIsNeitherRememberedNorCounted),
    // and the watch app's order is testTheWatchAppHandsEveryRelayedAlertToTheInbox's first check.

    // MARK: - F8: the torch waits for storage; orphaned clips are reaped

    /// Each clip start checks for storage before lighting the torch.
    func testTheTorchWaitsForTheStorageCheck() throws {
        let camera = try text("Malinois/Services/CameraController.swift")
        for (start, admission) in [("nonisolated func beginClip(", "pendingMovieDestinations(outputs: 1)"),
                                   ("nonisolated func beginBothClips(", "pendingMovieDestinations(outputs: 2)")] {
            let body = try section(camera, from: start, to: "\n    }\n")
            let check = try XCTUnwrap(body.range(of: admission), start)
            let torch = try XCTUnwrap(body.range(of: "setTorch(true"), start)
            XCTAssertLessThan(check.lowerBound, torch.lowerBound, "\(start) lights the torch only with somewhere to record")
        }
    }

    /// Pending clips no event took are removed after 30 days; recent ones, and files this app did
    /// not name, stay.
    func testOrphanedPendingClipsAreReapedAfterThirtyDays() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Item108Pending-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        func file(_ name: String, age days: Double) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data([0]).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)],
                                                  ofItemAtPath: url.path)
            return url
        }
        let old = try file(UUID().uuidString + ".mov", age: 31)
        let recent = try file(UUID().uuidString + ".mov", age: 2)
        let foreign = try file("notes.mov", age: 90)
        CameraController.sweepOrphanedPendingClips(in: root, olderThan: 30 * 86_400, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "a month-old orphan is reaped")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path), "a recent clip may still be attached")
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path), "only this app's own clips")
    }

    /// The app reaps them at launch, beside the legacy temporary-clip sweep: a month-old orphan in
    /// the pending-clip folder is gone soon after the launch's construction runs. Read from the app's
    /// source, this passed with the sweep inside a branch that never runs (the test-suite audit's
    /// probe W342; P4).
    func testTheAppReapsOrphanedPendingClipsAtLaunch() throws {
        let folder = CameraController.pendingClipsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let orphan = folder.appendingPathComponent(UUID().uuidString + ".mov")
        try Data([0]).write(to: orphan)
        defer { try? FileManager.default.removeItem(at: orphan) }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-31 * 86_400)],
                                              ofItemAtPath: orphan.path)
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true), entitlements: ProEntitlements(resolvedAs: .free),
                                                relaySend: { _ in })   // no WatchConnectivity in a test
        TestIsolation.track(services.engine)
        let deadline = Date().addingTimeInterval(5)
        while FileManager.default.fileExists(atPath: orphan.path), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path), "a month-old orphan is reaped at launch")
    }

    /// The launch keeps a clip that a note in the store's folder names, while it reaps an equally old orphan beside it:
    /// the sweep reads the notes in the folder the launch hands it, the store's (gpt6.2-astra-2 on aca31bf). Handed the
    /// camera's folder instead, where no notes are, it would keep nothing and take the clip. The clip waits for a later
    /// launch: a refused save left it, and the launch's own retry leaves it waiting, untouched, since it is past the
    /// store's whole byte budget (stretched here, sparse, after the refused save), which the retry checks before it
    /// writes anything, so the sweep reads the note as the test left it.
    func testTheLaunchKeepsAClipANoteNamesBesideAnOrphanItReaps() async throws {
        let folder = CameraController.pendingClipsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let switches = EventStore.SwitchesForTesting()
        let store = EventStore(switchesForTesting: switches)   // in the isolation's folder, as the launch's store is
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        store.add(event)
        store.drainIOForTesting()
        let named = folder.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(count: 4_096).write(to: named)
        defer { try? FileManager.default.removeItem(at: named) }
        switches.clipProtectionRefused = true   // iOS refuses the clip's protection: it stays waiting, named by its note
        let stored = await store.store(.clip(named), ext: "mov", attachingTo: event, camera: "rear", duration: 1)
        switches.clipProtectionRefused = false
        store.drainIOForTesting()
        XCTAssertNil(stored, "the save was refused: the clip waits, named by its note in the store's folder")
        let stretch = try FileHandle(forWritingTo: named)   // past the store's budget: the launch's retry leaves it
        try stretch.truncate(atOffset: UInt64(EventStore.maxMediaBytes) + 1)
        try stretch.close()
        let orphan = folder.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(count: 4_096).write(to: orphan)
        defer { try? FileManager.default.removeItem(at: orphan) }
        let monthOld = Date().addingTimeInterval(-31 * 86_400)
        for clip in [named, orphan] {
            try FileManager.default.setAttributes([.modificationDate: monthOld], ofItemAtPath: clip.path)
        }
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true), entitlements: ProEntitlements(resolvedAs: .free),
                                                relaySend: { _ in })   // no WatchConnectivity in a test
        TestIsolation.track(services.engine)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while FileManager.default.fileExists(atPath: orphan.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path), "the orphan is reaped at launch")
        XCTAssertTrue(FileManager.default.fileExists(atPath: named.path), "the clip its note names stays")
    }

    // MARK: - F6, F10, 8, 3: app text and the PIN pad

    /// Stealth's caption names the recording indicator instead of promising nothing is shown, as
    /// Settings shows it (laid out; it read the screen's source before: the test-suite audit's P4).
    func testTheStealthCaptionMentionsTheRecordingIndicator() throws {
        let shown = try settingsShownOnScreen(.response) { $0.responseMode = .stealth }
        let caption = try XCTUnwrap(shown.first { $0.hasPrefix("Covert:") }, "\(shown)")
        XCTAssertFalse(caption.contains("nothing is shown"))
        XCTAssertTrue(caption.contains("recording indicator"))
    }

    // F10 (after a wrong entry submitted at the confirmed length, the pad shows ✓ for the rest of that entry) is run on
    // the real pad: Item122SetAsideLogTests.testAWrongPINOnDeletesPadOpensNoConfirmation types a wrong PIN on a pad
    // that submits by itself and waits for its ✓; the ✓'s own rule, PINPad.showsSubmitKey, is
    // Item106PINAutoSubmitTests'. This file's test of the source line went in 1.15 (BACKLOG 265, base line 3: the
    // line's undo fails that test too).

    /// The Pro welcome says the developer cannot read the data, and that Apple cannot only with
    /// Advanced Data Protection on (1.5 (65) said event details were always end-to-end encrypted,
    /// which SECURITY.md contradicts), with no time clause. One test laying out the welcome screen,
    /// where item 108's and item 109's each read the same paragraph of its source (the test-suite
    /// audit's P4 and P2).
    func testTheProWelcomeSaysWhoCanReadTheData() throws {
        let welcome = TrialWelcomeView(onDismiss: {}).environmentObject(ProEntitlements(resolvedAs: .pro))
        let shown = try shownOnScreen(welcome).shown
        let note = try XCTUnwrap(shown.first { $0.hasPrefix("Nothing expires") }, "\(shown)")
        XCTAssertTrue(note.contains("the developer can't read them, and with Advanced Data Protection on, neither can Apple."))
        XCTAssertFalse(note.contains("nobody else can read it"))
        XCTAssertFalse(note.contains("end-to-end encrypted"))
        XCTAssertFalse(note.contains("apart from when each happened"))
    }

    /// Creating a PIN advises a code different from the iPhone's and Guided Access's, as the setup
    /// screen shows it (laid out; it read the screen's source before: the test-suite audit's P4).
    func testPINSetupAdvisesADifferentCode() throws {
        let shown = try shownOnScreen(PINSetupView(savePIN: { _ in false }, onDone: {})).shown
        let advice = try XCTUnwrap(shown.first { $0.hasPrefix("\(PINSetupView.defaultLength) digits.") }, "\(shown)")
        XCTAssertTrue(advice.contains("different from your iPhone passcode and your Guided Access passcode"))
    }

    // MARK: - 2A: an arm without Guided Access says what that means

    /// The warning shows exactly when the requirement was lifted for this arm and Guided Access is
    /// off, whether the first arm lifted it automatically or the owner did.
    func testAnArmWithoutGuidedAccessIsWarnedAbout() throws {
        XCTAssertTrue(ArmingView.showsUnconfinedWarning(liftedThisArm: true, guidedAccessOn: false))
        XCTAssertFalse(ArmingView.showsUnconfinedWarning(liftedThisArm: true, guidedAccessOn: true))
        XCTAssertFalse(ArmingView.showsUnconfinedWarning(liftedThisArm: false, guidedAccessOn: false),
                       "unlifted, the arm is refused and the required notice shows instead")
        XCTAssertTrue(ArmingView.unconfinedWarning.contains("unlocked"))
        XCTAssertTrue(ArmingView.unconfinedWarning.contains("Stay nearby"))
        XCTAssertFalse(ArmingView.unconfinedWarning.contains("\u{2014}"), "no em-dash")
    }

    /// Both arming screens show the warning, as laid out (item 124's test housekeeping: this read the
    /// screens' source before): the Guided Access step and the countdown, for an arm whose requirement
    /// was lifted while Guided Access is off (the simulator has none).
    @MainActor
    func testBothArmingScreensShowTheWarningForAnArmWithoutGuidedAccess() throws {
        // Each screen on an engine of its own: closing a test's window ends the arming screen, which
        // clears an unused lift (as leaving the screen does in the app).
        for countdown in [false, true] {
            let settings = AppSettings(alarm: true)
            settings.gracePeriodSeconds = 60
            settings.requireGuidedAccess = true
            let entitlements = ProEntitlements(resolvedAs: .trial)
            let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: CloudExfiltrator(),
                                                              camera: FakeCamera(), entitlements: entitlements,
                                                              timing: EngineCharacterizationTests.fastTiming))
            engine.beginArming()
            engine.liftGuidedAccessRequirementForThisArm()
            if countdown {
                engine.confirmGuidedAccessAndStartGrace()
                XCTAssertEqual(engine.state, .arming, "counting down")
            }
            let screen = ArmingView().environmentObject(engine).environmentObject(entitlements).environmentObject(settings)
            XCTAssertTrue(try shownOnScreen(screen).shown.contains(ArmingView.unconfinedWarning),
                          countdown ? "the countdown" : "the Guided Access step")
            engine.cancelArming()
        }
    }
}
