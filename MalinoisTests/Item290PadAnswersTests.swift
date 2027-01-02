//
//  Item290PadAnswersTests.swift
//  MalinoisTests
//
//  Two answers of a PIN pad since 1.18: an entry that iOS did not let Malinois compare is said, and no longer just vanishes; and a face or a finger that
//  iOS refuses at the Event Log or at Test sensors leaves a status entry, as a wrong PIN there does. Written before the change, red at that commit.
//

import LocalAuthentication
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290PadAnswersTests: XCTestCase {

    private static let pin = "2468", logGate = "Enter PIN to view log"
    private static let cannotCheck = "Malinois can't check a PIN right now. Try again in a moment."
    private static let enrolled = Data("faces".utf8)
    private static let refusedAtTheLog = "biometricRefused.log", refusedAtTheTest = "biometricRefused.test"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290PadAnswers")
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            PINScreenAuthentication.evaluateForTesting = nil
            PINScreenAuthentication.refusalForTesting = nil
            PINScreenAuthentication.kindForTesting = nil
            PINScreenAuthentication.contextForTesting = nil
            KeychainService.readStatusForTesting = nil
            KeychainService.resetAttempts()
            KeychainService.wipeStalePINData()
        }
        BiometricBinding.canEvaluateForTesting = nil
        BiometricBinding.stateForTesting = nil
        BiometricBinding.protectedDataAvailableForTesting = nil
        BiometricBinding.bindingReadForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - A PIN that can't be checked

    /// Said where nothing was compared and no wait is the reason; never of a wrong or a right PIN. Red: no such answer.
    func testWhenThePadSaysThatItCannotCheck() {
        XCTAssertTrue(PINEntryView.showsCannotCheck(.notChecked, lockedOut: false))
        XCTAssertFalse(PINEntryView.showsCannotCheck(.notChecked, lockedOut: true), "the wait has a line of its own")
        XCTAssertFalse(PINEntryView.showsCannotCheck(.wrong, lockedOut: false))
        XCTAssertFalse(PINEntryView.showsCannotCheck(.correct, lockedOut: false))
    }

    /// iOS doesn't let Malinois read the PIN: the pad says so, counts no try and tells its caller of none; the next digit takes the line off and the keys stay
    /// where they are; and once iOS answers again the right PIN opens. Red: the digits vanished without a word.
    func testAnEntryThatCannotBeComparedIsSaid() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        let opened = Count(), wrong = Count()
        let screen = try layOut(PINEntryView(title: Self.logGate, onSuccess: { opened.value += 1 }, onCancel: {}, onFailure: { wrong.value += 1 })
            .environmentObject(AppSettings(alarm: true)))
        defer { screen.close() }
        let up = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(up, "the pad: \(screen.recorder.shown)")
        for key in Self.pin.dropLast().map(String.init) { await press("PIN key " + key, on: screen) }
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed   // sealed, as while iOS holds it back
        await enterTheLastDigit(on: screen)
        let said = await settles { screen.recorder.shown.contains(Self.cannotCheck) }
        XCTAssertTrue(said, "said: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "and not as a wrong PIN")
        XCTAssertEqual([opened.value, wrong.value], [0, 0], "nothing opened, no wrong PIN told")
        KeychainService.readStatusForTesting = nil
        try await Task.sleep(for: .milliseconds(300))
        let keys = try keysTop(on: screen)
        await press("PIN key 2", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(Self.cannotCheck) }
        XCTAssertTrue(gone, "the next digit takes it off: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try keysTop(on: screen), keys, accuracy: 0.5, "the keys stay where they were")
        for key in Self.pin.dropFirst().dropLast().map(String.init) { await press("PIN key " + key, on: screen) }
        await enterTheLastDigit(on: screen)
        let opens = await settles { opened.value == 1 }
        XCTAssertTrue(opens, "the right PIN, once it can be compared")
    }

    /// During a wait after wrong PINs, which compares none either, the wait's own line stands alone. Red: the same, a guard.
    func testDuringAWaitItsOwnLineStandsAlone() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        let screen = try layOut(PINEntryView(title: Self.logGate, onSuccess: {}, onCancel: {}, onFailure: {})
            .environmentObject(AppSettings(alarm: true)))
        defer { screen.close() }
        let up = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(up, "the pad: \(screen.recorder.shown)")
        for key in Self.pin.dropLast().map(String.init) { await press("PIN key " + key, on: screen) }
        let uptime = ProcessInfo.processInfo.systemUptime
        KeychainService.writeLockoutValueForTesting("\(uptime + 20)|\(uptime)")   // begun since the pad last looked
        await enterTheLastDigit(on: screen)
        let waits = await settles { screen.recorder.shown.contains { $0.hasPrefix("Too many attempts.") } }
        XCTAssertTrue(waits, "the wait's line: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(Self.cannotCheck), "alone: \(screen.recorder.shown)")
        KeychainService.resetAttempts()
        let over = await settles { !screen.recorder.shown.contains { $0.hasPrefix("Too many attempts.") } }
        XCTAssertTrue(over, "the wait is over")
        XCTAssertFalse(screen.recorder.shown.contains(Self.cannotCheck), "nor after it: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "and it was no wrong PIN: \(screen.recorder.shown)")
    }

    // MARK: - A face or a finger that iOS refuses

    /// Which of iOS's answers say that it refused somebody (ADR 0109, as amended for 1.18). Red: no Cancel counted.
    func testWhichAnswersAreARefusal() {
        for kind in BiometricKind.allCases {
            for why in [LAError.Code.authenticationFailed, .userFallback, .biometryLockout] {
                XCTAssertTrue(PINScreenAuthentication.wasRefused(why, by: kind), "\(why.rawValue), \(kind)")
            }
            XCTAssertEqual(PINScreenAuthentication.wasRefused(.userCancel, by: kind), kind == .faceID, "Cancel, \(kind)")
            for why in [LAError.Code.systemCancel, .appCancel, .invalidContext, .notInteractive, .passcodeNotSet, .biometryNotAvailable, .biometryNotEnrolled] {
                XCTAssertFalse(PINScreenAuthentication.wasRefused(why, by: kind), "\(why.rawValue), \(kind)")
            }
            XCTAssertFalse(PINScreenAuthentication.wasRefused(nil, by: kind), "an answer Malinois does not know, \(kind)")
        }
    }

    /// An alert tapped while Malinois was armed brings the log's pad at the disarm, before whoever typed the PIN: their Cancel leaves no entry, "Enter Password"
    /// does. The same alert tapped on Home, while arming or during the countdown brings a pad that anybody can meet (ADR 0109, as amended for 1.18).
    /// Red: the cancelled arming left none.
    func testTheCancelOfAPadThatComesByItselfLeavesNoEntry() async throws {
        let taps = ["while armed", "while arming", "while it counts down", "on Home"]
        for kind in [BiometricKind.faceID, .touchID] { for tapped in taps { for why in [LAError.Code.userCancel, .userFallback] {
            let held = HeldAnswer(), rig = makeRig(), before = refusals(in: rig).count
            PINScreenAuthentication.kindForTesting = kind
            PINScreenAuthentication.refusalForTesting = why
            faceIDOn(rig.settings, held)
            rig.settings.gracePeriodSeconds = tapped == "while armed" ? 0 : 60
            if tapped != "on Home" { rig.engine.beginArming() }
            if ["while armed", "while it counts down"].contains(tapped) {
                rig.engine.confirmGuidedAccessAndStartGrace()
                let there = await settles { rig.engine.state == (tapped == "while armed" ? .armed : .arming) }
                XCTAssertTrue(there, "a control: \(rig.engine.state)")
            }
            RemotePushCoordinator.shared.onOpenEventLog?()
            if tapped == "while armed" { rig.engine.disarm() } else if tapped != "on Home" { rig.engine.cancelArming() }   // the first as at the right PIN
            XCTAssertEqual(rig.engine.eventLogAskedForWhileArmed, tapped == "while armed", "what the engine says of it, tapped \(tapped)")
            let entries = why == .userFallback || kind == .faceID && tapped != "while armed" ? 1 : 0
            rig.engine.guidedAccessWalkthroughDue = false   // what waits for Home would wait for it
            let screen = try layOut(home(rig))
            let asked = await settles { held.reply != nil }
            XCTAssertTrue(asked, "Face ID is asked: \(screen.recorder.shown)")
            held.give(false)
            let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
            XCTAssertTrue(keys, "the keys")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(refusals(in: rig).count - before, entries, "\(kind), tapped \(tapped), \(why.rawValue)")
            screen.close()
        } } }
    }

    /// At the Event Log a refused face leaves one entry that names the screen, and the keys come up; a Cancel of iOS's leaves none. Red: never an entry.
    func testARefusedFaceAtTheLogLeavesAnEntry() async throws {
        try await refusedFaces(at: HomeView.eventLogAction, kind: Self.refusedAtTheLog)
    }

    /// The same at Test sensors. Red: never an entry.
    func testARefusedFaceAtTestSensorsLeavesAnEntry() async throws {
        try await refusedFaces(at: HomeView.testSensorsAction, kind: Self.refusedAtTheTest)
    }

    private func refusedFaces(at button: String, kind: String) async throws {
        for (iOSs, why, entries) in [(BiometricKind.faceID, LAError.Code.authenticationFailed, 1), (.faceID, .userFallback, 1), (.faceID, .biometryLockout, 1),
                                     (.faceID, .userCancel, 1), (.faceID, .systemCancel, 0), (.touchID, .authenticationFailed, 1), (.touchID, .userCancel, 0)] {
            let held = HeldAnswer(), rig = makeRig(), before = refusals(in: rig).count
            PINScreenAuthentication.kindForTesting = iOSs
            PINScreenAuthentication.refusalForTesting = why
            faceIDOn(rig.settings, held)
            let screen = try layOut(home(rig))
            await press(button, on: screen)
            let asked = await settles { held.reply != nil }
            XCTAssertTrue(asked, "\(why.rawValue): Face ID is asked: \(screen.recorder.shown)")
            held.give(false)
            let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
            XCTAssertTrue(keys, "\(why.rawValue): the keys: \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(refusals(in: rig).dropLast(before), ArraySlice(repeating: kind, count: entries), "\(why.rawValue)")
            screen.close()
        }
    }

    /// A pad opened again and again: five entries that nobody has read, both screens together, and then one each ten minutes, by a clock that no setting moves. Another
    /// device's count for nothing here. Red: a sixth where the iPhone's own clock was set ten minutes on, or back.
    func testTriesOneAfterTheOtherDoNotFillTheLog() {
        let rig = makeRig(), start = ContinuousClock.now
        var passed: Duration = .zero
        rig.engine.lapseClockForTesting = { start + passed }
        for _ in 0..<5 {
            rig.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: Self.refusedAtTheLog, sourceDevice: "Another iPhone"))
        }
        for _ in 0..<4 { rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog) }
        for _ in 0..<4 { rig.engine.noteBiometricRefused(.biometricRefusedAtTestSensors) }
        XCTAssertEqual(refusals(in: rig).count, 5)
        for (after, entries, what) in [(590, 5, "not ten minutes yet"), (600, 6, "ten minutes later"),
                                       (1_190, 6, "ten minutes from that one"), (1_200, 7, "and again")] as [(Int, Int, String)] {
            passed = .seconds(after)
            rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog)
            XCTAssertEqual(refusals(in: rig).count, entries, what)
        }
    }

    /// The five that count are those that nobody has read, whatever the iPhone's clock said as they were written: with a clock set back or on since there is no
    /// sixth, and once the Event Log has been opened the next one comes at once. Red: five that were read a moment ago left the next one out, and a clock set
    /// anew let it in.
    func testWhatWasReadMakesRoomAndASetClockDoesNot() {
        for written in [-3_600.0, 0, 3_600] {
            let rig = makeRig(), at = Date().addingTimeInterval(written)
            rig.store.markAllSeen()
            let before = refusals(in: rig).count
            for _ in 0..<4 { rig.store.add(Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: Self.refusedAtTheTest)) }
            for _ in 0..<2 { rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog) }
            XCTAssertEqual(refusals(in: rig).count - before, 5, "five unread, \(written) seconds from now")
            rig.store.markAllSeen(opening: true)
            rig.store.markAllSeen()
            rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog)
            XCTAssertEqual(refusals(in: rig).count - before, 6, "read, \(written) seconds from now")
            rig.store.drainIOForTesting()
        }
    }

    /// The first try after a start of Malinois has its entry, though five of the owner's own are still unread, a second later or a day; the ten minutes run from it.
    /// So nobody's try is hidden by a start, which anybody can bring about: many starts leave many entries. Red: the ten minutes ran from the start.
    func testTheFirstTryAfterAStartHasItsEntry() {
        for (tries, entries) in [([0, 599, 600], [1, 1, 2]), ([86_400, 86_401], [1, 1])] {
            let earlier = makeRig()
            earlier.store.markAllSeen()
            for _ in 0..<5 { earlier.engine.noteBiometricRefused(.biometricRefusedAtTheLog) }
            earlier.store.drainIOForTesting()
            let rig = makeRig(), start = ContinuousClock.now, before = refusals(in: rig).count
            XCTAssertEqual(before, refusals(in: earlier).count, "a control: the log is read again")
            for (seconds, more) in zip(tries, entries) {
                rig.engine.lapseClockForTesting = { start + .seconds(seconds) }
                rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog)
                XCTAssertEqual(refusals(in: rig).count - before, more, "\(seconds) seconds after the start")
            }
            rig.store.drainIOForTesting()
        }
    }

    /// The reason comes from iOS's own answer. Red: it was thrown away there.
    func testTheReasonIsTheOneIOSGives() async throws {
        PINScreenAuthentication.kindForTesting = .faceID
        for (why, entries) in [(LAError.Code.authenticationFailed, 1), (.userFallback, 1), (.userCancel, 1), (.systemCancel, 0)] {
            let rig = makeRig(), before = refusals(in: rig).count
            faceIDOn(rig.settings, HeldAnswer())
            PINScreenAuthentication.evaluateForTesting = nil
            PINScreenAuthentication.contextForTesting = { AnsweringContext(why) }
            let screen = try layOut(home(rig))
            await press(HomeView.eventLogAction, on: screen)
            let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
            XCTAssertTrue(keys, "\(why.rawValue): the keys: \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(refusals(in: rig).count - before, entries, "\(why.rawValue)")
            screen.close()
        }
    }

    /// Each of iOS's reasons arrives as iOS gave it, whether this Simulator has a face or a finger to look for. A guard.
    func testEachReasonArrivesAsIOSGaveIt() async {
        for why in [LAError.Code.authenticationFailed, .userCancel, .userFallback, .systemCancel, .biometryLockout] {
            let told: LAError.Code? = await withCheckedContinuation { told in
                PINScreenAuthentication.evaluate(AnsweringContext(why), policy: .deviceOwnerAuthenticationWithBiometrics, reason: "a test") { _, reason in
                    told.resume(returning: reason)
                }
            }
            XCTAssertEqual(told, why)
        }
    }

    /// The entry is counted as new, and Home asks for the log. Red: no entry.
    func testHomeCountsItAndAsksForTheLog() async throws {
        let rig = makeRig()
        rig.engine.noteBiometricRefused(.biometricRefusedAtTheLog)
        XCTAssertEqual(rig.store.newRecordCount, 1)
        XCTAssertEqual(rig.store.events.first?.sensorSummary, "Face or finger not recognized when opening the Event Log")
        XCTAssertEqual(HomeAfterDisarm(of: rig.store, reArmNotice: false).lines, [.readTheLog])
    }

    /// A lockout that stood before the pad came up: iOS is asked nothing, so no face was looked at, and there is no entry. A guard: green before the change.
    func testALockoutThatStoodBeforeLeavesNoEntry() async throws {
        let held = HeldAnswer(), rig = makeRig()
        PINScreenAuthentication.refusalForTesting = .biometryLockout
        faceIDOn(rig.settings, held)
        BiometricBinding.canEvaluateForTesting = false   // iOS's answer while Face ID is locked
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the pad with its keys: \(screen.recorder.shown)")
        XCTAssertNil(held.reply, "no request")
        XCTAssertEqual(refusals(in: rig), [])
    }

    /// An answer that comes when the pad has gone writes nothing. A guard: green before the change.
    func testARefusalAfterThePadHasGoneWritesNothing() async throws {
        let held = HeldAnswer(), rig = makeRig()
        PINScreenAuthentication.refusalForTesting = .authenticationFailed
        faceIDOn(rig.settings, held)
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        await press("Cancel: " + Self.logGate, on: screen)
        let gone = await settles { !screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(gone, "the pad has gone")
        held.give(false)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(refusals(in: rig), [])
    }

    /// Settings and ARM offer no face, so they have no such entry. Red: no answer to the question.
    func testOnlyTheTwoScreensThatTakeAFaceHaveAnEntry() {
        XCTAssertEqual(HomeView.Gate.log.refusedBiometricKind, .biometricRefusedAtTheLog)
        XCTAssertEqual(HomeView.Gate.test.refusedBiometricKind, .biometricRefusedAtTestSensors)
        for gate in [HomeView.Gate.settings, .arm] {
            XCTAssertNil(gate.refusedBiometricKind, gate.prompt)
            XCTAssertFalse(gate.allowsBiometrics, "a control")
        }
    }

    // MARK: - Helpers

    private final class Count { var value = 0 }

    /// iOS's answer to a pad's request, given when the test says.
    private final class HeldAnswer {
        var reply: (@Sendable (Bool) -> Void)?

        func give(_ ok: Bool) {
            let reply = self.reply
            self.reply = nil
            reply?(ok)
        }
    }

    /// A context that answers every request with a no and this reason, on a thread of its own, as iOS does.
    private final class AnsweringContext: LAContext {
        private let why: LAError.Code

        init(_ why: LAError.Code) {
            self.why = why
            super.init()
        }

        override func evaluatePolicy(_ policy: LAPolicy, localizedReason: String, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
            let error = LAError(why)
            DispatchQueue.global().async { reply(false, error) }
        }
    }

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
    }

    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true), store = EventStore(), cloud = CloudExfiltrator()
        settings.requireGuidedAccess = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud, camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, store: store, settings: settings, cloud: cloud)
    }

    private func home(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud).environmentObject(rig.store)
            .environmentObject(CameraController())
            .environment(\.scenePhase, .active)
    }

    /// Face ID unlock on in `settings` and tied to the faces enrolled, iOS's answers given when the test says.
    private func faceIDOn(_ settings: AppSettings, _ held: HeldAnswer) {
        KeychainService.resetAttempts()
        settings.biometricUnlock = true
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = true
        BiometricBinding.bindingReadForTesting = { (errSecSuccess, Self.enrolled) }
        PINScreenAuthentication.evaluateForTesting = { _, reply in held.reply = reply }
    }

    /// This iPhone's entries on a refused face or finger in the log, the newest first: an earlier rig's of the same test too.
    private func refusals(in rig: Rig) -> [String] {
        rig.store.events.filter { !$0.isMirrored }.compactMap(\.stateChange).filter { $0.hasPrefix("biometricRefused.") }
    }

    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// A pad that knows the PIN's length submits by itself; one that doesn't has a ✓.
    private func enterTheLastDigit(on screen: Screen) async {
        await press("PIN key " + String(Self.pin.suffix(1)), on: screen)
        screen.recorder.actions["PIN key ✓"]?()
    }

    private func keysTop(on screen: Screen) throws -> CGFloat {
        try XCTUnwrap(screen.recorder.frames.filter { $0.key.hasPrefix("PIN key ") }.map(\.value.minY).min(), "no keys laid out")
    }

    /// Presses the key or button `label` names, once it is offered.
    private func press(_ label: String, on screen: Screen) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
    }

    private func settles(_ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }
}
