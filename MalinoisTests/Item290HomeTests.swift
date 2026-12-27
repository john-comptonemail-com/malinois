//
//  Item290HomeTests.swift
//  MalinoisTests
//
//  BACKLOG item 290: Home's small change in 1.17 (docs/design/1.17/small-fixes-home.md), through the real Home laid out in a
//  window. A PIN pad's answer and Cancel count only for the opening they belong to; a tapped tamper alert wins over what an
//  earlier answer would open, and waits while Settings or Test Sensors is open or Malinois is not in
//  front; every wait ends; the rating request waits for the walkthrough and for an answer about to open something; two
//  lines turn grey. Five of these start from the outside look's own tests (GPT-6 in Codex on 2e42c200, h4, h5, h6 and h9).
//  Written before the change, red at that commit unless marked a guard.
//

import Combine
import LocalAuthentication
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290HomeTests: XCTestCase {
    private static let enrolled = Data("faces".utf8)
    private static let logGate = HomeView.Gate.log.prompt

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Home")
        MainActor.assumeIsolated { KeychainService.wipeStalePINData() }
    }

    override func tearDown() {
        // XCTest's tearDown runs on the main thread, not as main-actor code (item 97).
        MainActor.assumeIsolated {
            PINScreenAuthentication.evaluateForTesting = nil
            KeychainService.wipeStalePINData()
            KeychainService.resetAttempts()
        }
        BiometricBinding.canEvaluateForTesting = nil
        BiometricBinding.stateForTesting = nil
        BiometricBinding.protectedDataAvailableForTesting = nil
        BiometricBinding.bindingReadForTesting = nil
        KeychainService.clearEnrolledBiometricState()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - An answer counts only for its own opening

    /// The log's pad, closed by the background and asked for again: the first opening's right answer and Cancel, given to
    /// Home past the pad's own check, neither open nor close anything, and the second opening's answer opens the log (h5).
    /// Red: the first one's answer opened the log.
    func testAnEarlierOpeningsAnswerAndCancelDoNothingToTheNext() async throws {
        let held = HeldAnswer(), phase = Phase()
        let (_, screen) = try faceIDHome(held, phase: phase)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        try await padIsUp(.log, held, screen)
        let oldAnswer = try XCTUnwrap(screen.recorder.actions[HomeView.answerAction(.log)])
        let oldCancel = try XCTUnwrap(screen.recorder.actions["Cancel: " + Self.logGate])
        held.reply = nil
        phase.value = .background
        try await nothingIsOver(screen)
        phase.value = .active
        try await Task.sleep(for: .milliseconds(200))
        await press(HomeView.eventLogAction, on: screen)
        let second = try await padIsUp(.log, held, screen)
        for (name, late) in [("Cancel", oldCancel), ("answer", oldAnswer)] {
            late()
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertTrue(screen.host.presentedViewController === second, "the first one's \(name) closed the second")
            XCTAssertFalse(screen.recorder.offeredEver.contains(HomeView.eventLogBack), "the first one's \(name) opened the log")
        }
        held.give(true)
        let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(opened, "the second opening's own answer")
    }

    /// Test Sensors' right answer reaching Home just after its pad was taken down, by the background, by Cancel or by a
    /// tapped alert: no test starts, then or on the return, and the alert's pad stays. Red: the test started.
    func testAnAnswerAfterItsPadWasTakenDownOpensNothing() async throws {
        for way in ["the background", "Cancel", "an alert"] {
            let held = HeldAnswer(), phase = Phase()
            let (rig, screen) = try faceIDHome(held, phase: phase)
            let starts = Count()
            let watch = rig.engine.$dryRunActive.filter { $0 }.sink { _ in starts.value += 1 }
            await press(HomeView.testSensorsAction, on: screen)
            try await padIsUp(.test, held, screen)
            let answer = try XCTUnwrap(screen.recorder.actions[HomeView.answerAction(.test)])
            switch way {
            case "the background": phase.value = .background
            case "Cancel": screen.recorder.actions["Cancel: " + HomeView.Gate.test.prompt]?()
            default: tapAnAlert()
            }
            try await Task.sleep(for: .milliseconds(20))   // Home has heard of it
            answer()
            try await Task.sleep(for: .milliseconds(700))
            phase.value = .active
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(starts.value, 0, "\(way): a test started")
            if way == "an alert" { XCTAssertTrue(screen.recorder.shown.contains(Self.logGate), "the alert's pad stays") }
            watch.cancel()
            screen.close()
        }
    }

    // MARK: - A tapped alert wins over what an answer would open

    /// Test Sensors' answer is given and its pad is closing; an alert tapped then brings the log's pad, and Cancel there
    /// starts no test (f5d1). Red: the test started after the Cancel.
    func testAnAlertJustAfterAnAnswerWinsOverWhatItWouldOpen() async throws {
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        let starts = Count()
        let watch = rig.engine.$dryRunActive.filter { $0 }.sink { _ in starts.value += 1 }
        defer { watch.cancel() }
        await press(HomeView.testSensorsAction, on: screen)
        let old = try await padIsUp(.test, held, screen)
        held.give(true)
        let closing = await settles { old.isBeingDismissed }
        XCTAssertTrue(closing, "a control: the answered pad is closing")
        tapAnAlert()
        try await padIsUp(.log, held, screen)   // up for good: a Cancel while it still comes up closes it only later
        await press("Cancel: " + Self.logGate, on: screen)
        try await nothingIsOver(screen, "after the Cancel")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(starts.value, 0, "Test Sensors started")
    }

    /// The same with Malinois not in front, where the alert cannot be taken yet: the answered pad closes, no test starts, and
    /// the return alone brings a pad for the log that works (the look's first test). Red: the alert was taken at once.
    func testAnAlertWhileInactiveWinsOverAnAnswerAndComesOnTheReturn() async throws {
        let held = HeldAnswer(), phase = Phase()
        let (rig, screen) = try faceIDHome(held, phase: phase)
        defer { screen.close() }
        let starts = Count()
        let watch = rig.engine.$dryRunActive.filter { $0 }.sink { _ in starts.value += 1 }
        defer { watch.cancel() }
        await press(HomeView.testSensorsAction, on: screen)
        try await padIsUp(.test, held, screen)
        phase.value = .inactive
        try await Task.sleep(for: .milliseconds(200))
        tapAnAlert()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(rig.engine.eventLogOpenRequested, "the alert waits")
        XCTAssertFalse(screen.recorder.shown.contains(Self.logGate), "nothing new while not in front")
        held.give(true)
        try await nothingIsOver(screen)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(starts.value, 0, "a test started behind the wait")
        XCTAssertTrue(rig.engine.eventLogOpenRequested, "and it still waits once the pad has gone")
        XCTAssertNil(screen.host.presentedViewController, "nothing comes while not in front: \(screen.recorder.shown)")
        phase.value = .active
        try await padIsUp(.log, held, screen)
        held.give(true)
        let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(opened, "the fresh pad's answer opens the log")
        XCTAssertEqual(starts.value, 0, "a test started, if only briefly")
    }

    /// ARM's right PIN, then an alert before ARM's pad has gone: the log's pad comes, and no arm begins, then or after Cancel
    /// there (ADR 0054's decision 1, qualified). Red: the arm began after the Cancel.
    func testAnAlertJustAfterARMsPINStartsNoArm() async throws {
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        await press(HomeView.armAction, on: screen)
        let asked = await settles { screen.recorder.shown.contains(HomeView.Gate.arm.prompt) }
        XCTAssertTrue(asked, "a control: ARM asks for the PIN: \(screen.recorder.shown)")
        let old = try await cover(screen)
        screen.recorder.actions[HomeView.answerAction(.arm)]?()
        let closing = await settles { old.isBeingDismissed }
        XCTAssertTrue(closing, "a control: ARM's pad is closing")
        tapAnAlert()
        let log = await settles { screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(log, "the log's pad: \(screen.recorder.shown)")
        XCTAssertEqual(rig.engine.state, .disarmed, "no arm")
        await press("Cancel: " + Self.logGate, on: screen)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(rig.engine.state, .disarmed, "nor after the Cancel")
    }

    // MARK: - A tapped alert waits, and every wait ends

    /// The screens Home opens over itself.
    private enum Over: CaseIterable { case settings, test }

    /// Opens `over` on Home and waits until it is up.
    private func open(_ over: Over, _ rig: Rig, _ screen: Screen) async throws {
        let gate: HomeView.Gate = over == .settings ? .settings : .test
        await press(over == .settings ? HomeView.settingsAction : HomeView.testSensorsAction, on: screen)
        let asked = await settles { screen.recorder.shown.contains(gate.prompt) }
        XCTAssertTrue(asked, "\(over): its pad")
        _ = try await cover(screen)
        screen.recorder.actions[HomeView.answerAction(gate)]?()
        let up = await settles {
            switch over {
            case .settings: screen.recorder.actions[SettingsView.doneAction] != nil
            case .test: rig.engine.dryRunActive
            }
        }
        XCTAssertTrue(up, "\(over) is open: \(screen.recorder.shown)")
        _ = try await cover(screen)
    }

    /// An alert with Settings or Test Sensors open waits, the screen staying as it is and a test running on, and the log's pad
    /// comes once it has closed, by Done or by the hand. Red: the pad came at once.
    func testAnAlertWaitsForTheScreenThatIsOpen() async throws {
        for over in Over.allCases {
            let held = HeldAnswer()
            let (rig, screen) = try faceIDHome(held)
            let starts = Count()
            let watch = rig.engine.$dryRunActive.filter { $0 }.sink { _ in starts.value += 1 }
            try await open(over, rig, screen)
            let shown = screen.host.presentedViewController
            tapAnAlert()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertTrue(rig.engine.eventLogOpenRequested, "\(over): the alert waits")
            XCTAssertTrue(screen.host.presentedViewController === shown, "\(over): it stays")
            XCTAssertFalse(screen.recorder.shown.contains(Self.logGate), "\(over): no pad over it")
            switch over {
            case .settings: screen.recorder.actions[SettingsView.doneAction]?()
            case .test: screen.host.dismiss(animated: true)
            }
            try await padIsUp(.log, held, screen, "\(over)")
            held.give(true)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(opened, "\(over): its answer opens the log")
            XCTAssertEqual(starts.value, over == .test ? 1 : 0, "\(over): tests started")
            watch.cancel()
            screen.close()
        }
    }

    /// The waits the background ends: Settings and Test Sensors, which it closes, and Settings asked for and taken back before
    /// it was drawn. Nothing comes while Malinois is away, and
    /// the return brings the log's pad. Red: the pad came at once, or was taken away with the background.
    func testTheReturnEndsAWaitTheBackgroundInterrupted() async throws {
        for way in ["Settings", "Settings, not drawn yet", "Test Sensors"] {
            let held = HeldAnswer(), phase = Phase()
            let (rig, screen) = try faceIDHome(held, phase: phase)
            if way == "Settings, not drawn yet" {
                await press(HomeView.settingsAction, on: screen)
                let asked = await settles { screen.recorder.shown.contains(HomeView.Gate.settings.prompt) }
                XCTAssertTrue(asked, way)
                _ = try await cover(screen)
                screen.recorder.actions[HomeView.answerAction(.settings)]?()
                let gone = await settles { !screen.recorder.shown.contains(HomeView.Gate.settings.prompt) }
                XCTAssertTrue(gone, way)
            } else {
                try await open(way == "Settings" ? .settings : .test, rig, screen)
                tapAnAlert()
                try await Task.sleep(for: .milliseconds(300))
            }
            phase.value = .background
            if way == "Settings, not drawn yet" { tapAnAlert() }
            try await Task.sleep(for: .milliseconds(200))
            try await nothingIsOver(screen, way)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(rig.engine.eventLogOpenRequested, "\(way): the alert waits while away")
            phase.value = .inactive
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(rig.engine.eventLogOpenRequested, "\(way): and until Malinois is in front")
            phase.value = .active
            try await padIsUp(.log, held, screen, way)
            screen.close()
        }
    }

    /// An alert in the very moment a screen closes: Done in Settings, and Cancel on the log's own pad. The log's pad comes by
    /// itself, the tapped alert not lost, and its answer opens the log (h9). Printed, for the page: whether a press of Home's
    /// button can fall into that moment too, and, if the answer does not open the log, what the owner finds then. Until
    /// 2026-12-23 the test pressed Event Log itself where no pad had come (1.17's review by Mythos, finding 22). Red in every run
    /// before the pad's own fix (2026-12-22): iOS took the pad away on its way up and brought it back, its visit had ended for good,
    /// and it came back without keys and took no answer.
    func testAnAlertAsAScreenClosesLeavesAWorkingWayToTheLog() async throws {
        for way in ["Done in Settings", "Cancel on the log's pad"] {
            let held = HeldAnswer()
            let (rig, screen) = try faceIDHome(held)
            let at = Date()
            rig.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion]))   // something new for Home to count
            let new = rig.store.newRecordCount
            _ = await settles { self.eventLogButton(on: screen) != nil }
            let button = eventLogButton(on: screen)
            let alone = button.map { reachesHome($0, on: screen) }
            if way == "Done in Settings" {
                try await open(.settings, rig, screen)
            } else {
                await press(HomeView.eventLogAction, on: screen)
                try await padIsUp(.log, held, screen)
            }
            held.reply = nil
            let closing = try XCTUnwrap(screen.host.presentedViewController)
            screen.recorder.actions[way == "Done in Settings" ? SettingsView.doneAction : "Cancel: " + Self.logGate]?()
            let leaves = await settles { closing.isBeingDismissed }
            XCTAssertTrue(leaves, "\(way): a control, it is closing")
            tapAnAlert()
            var pressable = false
            for _ in 0..<120 {   // 1.2 seconds and a little more
                if closing.viewIfLoaded?.window != nil, let button { pressable = pressable || reachesHome(button, on: screen) }
                try await Task.sleep(for: .milliseconds(10))
            }
            print("Item290HomeTests: \(way): while it closes a finger \(pressable ? "reaches" : "does not reach") Home's Event Log "
                  + "button (with nothing over Home: \(alone.map { $0 ? "reaches" : "does not reach" } ?? "not known"))")
            try await padIsUp(.log, held, screen, "\(way), by itself:")
            held.give(true)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(opened, "\(way): its answer opens the log")
            if !opened { await tellWhatIsLeft(way, new: new, held, rig, screen) }
            screen.close()
        }
    }

    /// The same two moments with Face ID unlock off, the PIN the only way in: the log's pad has its keys, and the right PIN
    /// opens the log. Red: a pad with a title and Cancel alone.
    func testWithFaceIDOffAPadAskedForAsAScreenClosesHasItsKeysAndThePINOpensTheLog() async throws {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"), "the PIN was set")
        for way in ["Done in Settings", "Cancel on the log's pad"] {
            let held = HeldAnswer()
            let (rig, screen) = try faceIDHome(held)
            defer { screen.close() }
            rig.settings.biometricUnlock = false
            try await tapAnAlertAsAScreenCloses(way, held, rig, screen)
            XCTAssertTrue(screen.recorder.shown.contains(Self.logGate), "\(way): the log's pad: \(screen.recorder.shown)")
            let keys = await settles { screen.recorder.actions["PIN key 2"] != nil }
            XCTAssertTrue(keys, "\(way): its keys: \(screen.recorder.shown)")
            guard keys else { continue }
            await submit("2468", on: screen)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(opened, "\(way): the PIN opens the log")
            XCTAssertTrue(held.asked.isEmpty, "\(way): Face ID was asked")
        }
    }

    /// The same two moments, Face ID on: the pad asks once on its way up and once more when it is brought back. The first
    /// request's success, given late, opens nothing and leaves the pad waiting for the second, whose success opens the log.
    /// Red: no second request.
    func testALateAnswerToAPadsFirstVisitOpensNothingInItsSecond() async throws {
        for way in ["Done in Settings", "Cancel on the log's pad"] {
            let held = HeldAnswer()
            let (rig, screen) = try faceIDHome(held)
            defer { screen.close() }
            try await tapAnAlertAsAScreenCloses(way, held, rig, screen)
            let pad = try await padIsUp(.log, held, screen, way)
            let asked = held.asked
            XCTAssertGreaterThanOrEqual(asked.count, 2, "\(way): asked on the way up, and again once brought back")
            guard asked.count >= 2 else { continue }
            for late in asked.dropLast() { late(true) }
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "\(way): the first visit's answer opened the log")
            XCTAssertTrue(screen.host.presentedViewController === pad, "\(way): the pad stays")
            XCTAssertTrue(screen.recorder.shown.contains(PINEntryView.biometricWaitReport), "\(way): waiting for its own answer")
            asked.last?(true)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(opened, "\(way): its own answer opens the log")
        }
    }

    /// A pad alone, its presenter leaving it up, taken away by a screen pushed over it and brought back. Before any end of
    /// its own it starts afresh: a new request, and no key drawn on the way. After its Cancel, a success, a Cancel with its
    /// keys up or the right PIN, it is taken away and brought back once more: no request, no key, and nothing more opened by
    /// a late success. Red: no new request at the first return. The second half is a guard (f5d2, f5d17, f5e4).
    func testAPadBroughtBackStartsAfreshButNeverAfterItsCancelOrARightAnswer() async throws {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"), "the PIN was set")
        for exit in ["Cancel", "a success", "Cancel with its keys up", "the right PIN"] {
            let held = HeldAnswer(), opened = Count(), covered = Covered()
            let settings = AppSettings(alarm: true)
            faceIDOn(settings, held)
            let pad = PINEntryView(title: Self.logGate, allowBiometrics: true, onSuccess: { opened.value += 1 }, onCancel: {},
                                   onFailure: {}).environmentObject(settings).environment(\.scenePhase, .active)
            let screen = try layOut(CoverHost(covered: covered, content: pad))
            defer { screen.close() }
            let asked = await settles { held.asked.count == 1 }
            XCTAssertTrue(asked, "\(exit): Face ID is asked")
            await takeAwayAndBringBack(covered, screen, exit)
            let again = await settles { held.asked.count == 2 }
            XCTAssertTrue(again, "\(exit): brought back, it asks afresh: \(held.asked.count)")
            XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "\(exit): a key drawn on the way")
            guard again else { continue }
            switch exit {
            case "Cancel": await press("Cancel: " + Self.logGate, on: screen)
            case "a success": held.give(true)
            default:
                held.give(false)
                let keys = await settles { screen.recorder.actions["PIN key 2"] != nil }
                XCTAssertTrue(keys, "\(exit): its keys after a refusal")
                if exit == "the right PIN" { await submit("2468", on: screen) } else { await press("Cancel: " + Self.logGate, on: screen) }
            }
            try await Task.sleep(for: .milliseconds(300))
            let right = exit == "a success" || exit == "the right PIN" ? 1 : 0
            XCTAssertEqual(opened.value, right, "\(exit): a control, what it opened")
            let mark = screen.recorder.offeredInOrder.count
            await takeAwayAndBringBack(covered, screen, exit)
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(held.asked.count, 2, "\(exit): no request after it")
            let keys = screen.recorder.offeredInOrder.dropFirst(mark).filter { $0.hasPrefix("PIN key") }
            XCTAssertTrue(keys.isEmpty, "\(exit): keys drawn after it: \(keys)")
            for late in held.asked { late(true) }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(opened.value, right, "\(exit): a late success opened something")
        }
    }

    /// Whether another screen is pushed over a `CoverHost`'s content.
    private final class Covered: ObservableObject { @Published var on = false }

    /// `content` at the root of a navigation stack, with another screen pushed over it while `covered` is on: iOS takes the
    /// content off the screen, and brings the same one back when it is off again.
    private struct CoverHost<Content: View>: View {
        @ObservedObject var covered: Covered
        let content: Content
        var body: some View {
            NavigationStack { content.navigationDestination(isPresented: $covered.on) { Text("Over the pad") } }
        }
    }

    private func takeAwayAndBringBack(_ covered: Covered, _ screen: Screen, _ what: String) async {
        covered.on = true
        let gone = await settles { !screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(gone, "\(what): a control, the pad is taken away")
        try? await Task.sleep(for: .milliseconds(300))
        covered.on = false
        let back = await settles { screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(back, "\(what): a control, the pad is brought back")
    }

    /// Settings closed by Done, or the log's own pad by Cancel, with an alert tapped while it closes, and a little over a
    /// second for the one to go and the log's pad to be up for good. `held` starts afresh as the closing starts.
    private func tapAnAlertAsAScreenCloses(_ way: String, _ held: HeldAnswer, _ rig: Rig, _ screen: Screen) async throws {
        let byDone = way == "Done in Settings"
        if byDone {
            try await open(.settings, rig, screen)
        } else {
            await press(HomeView.eventLogAction, on: screen)
            let up = await settles { screen.recorder.shown.contains(Self.logGate) }
            XCTAssertTrue(up, "\(way): a control, the first pad")
        }
        let closing = try await cover(screen)
        held.reply = nil
        held.asked = []
        screen.recorder.actions[byDone ? SettingsView.doneAction : "Cancel: " + Self.logGate]?()
        let leaves = await settles { closing.isBeingDismissed }
        XCTAssertTrue(leaves, "\(way): a control, it is closing")
        tapAnAlert()
        try await Task.sleep(for: .milliseconds(1200))
    }

    /// Types `pin` on the pad up, then ✓ if the pad asks for it.
    private func submit(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) {
            await press("PIN key " + digit, on: screen)
            try? await Task.sleep(for: .milliseconds(50))
        }
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
    }

    /// The middle of Home's Event Log button, whatever it counts, nil before it is laid out.
    private func eventLogButton(on screen: Screen) -> CGPoint? {
        screen.recorder.frames.first { $0.key.hasPrefix(HomeView.eventLogAction) }.map { CGPoint(x: $0.value.midX, y: $0.value.midY) }
    }

    /// Whether iOS would hand Home a finger at `point`, and not a screen or a closing screen's cover over it.
    private func reachesHome(_ point: CGPoint, on screen: Screen) -> Bool {
        screen.window.hitTest(point, with: nil)?.isDescendant(of: screen.host.view) ?? false
    }

    /// Prints what the owner finds when the right answer on the log's pad opened nothing: whether the pad is still over Home,
    /// whether Home still counts what is `new`, and whether the next press of Event Log, and the next alert, lead to the log.
    private func tellWhatIsLeft(_ way: String, new: Int, _ held: HeldAnswer, _ rig: Rig, _ screen: Screen) async {
        let over = screen.host.presentedViewController != nil
        print("Item290HomeTests: \(way): after the answer the pad is \(over ? "still up" : "gone"), Home counts "
              + "\(rig.store.newRecordCount) of \(new) new, and shows \(screen.recorder.shown)")
        if over {
            screen.recorder.actions["Cancel: " + Self.logGate]?()
            let gone = await settles { screen.host.presentedViewController == nil }
            print("Item290HomeTests: \(way): Cancel \(gone ? "closes it" : "does not close it")")
        }
        let ways: [(name: String, ask: @MainActor () -> Void)] = [
            ("the next alert", { self.tapAnAlert() }),
            ("the next press of Event Log", { screen.recorder.actions[HomeView.eventLogAction]?() }),
        ]
        for (name, ask) in ways {
            held.reply = nil
            ask()
            let asked = await settles { held.reply != nil }
            try? await Task.sleep(for: .seconds(1))   // the pad up for good
            held.give(true)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            print("Item290HomeTests: \(way): \(name) \(asked ? "brings a pad" : "brings no pad") and "
                  + (opened ? "opens the log" : "does not open the log"))
            if opened { return }
        }
    }

    /// A wrong PIN on Settings' pad, in the moment an alert puts the log's in its place: recorded once, naming Settings' pad.
    /// A guard: which opening is up decides nothing about the record. Given through the pad's own answer, as it was handed to the
    /// pad, taken while that pad is up: before, a copy of it on Home was pressed, and the pad's could leave the entry out unnoticed
    /// (BACKLOG 290, the audit's 160).
    func testAWrongPINIsRecordedThoughAnAlertTookItsPadsPlace() async throws {
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        await press(HomeView.settingsAction, on: screen)
        let asked = await settles { screen.recorder.shown.contains(HomeView.Gate.settings.prompt) }
        XCTAssertTrue(asked, "Settings' pad")
        let wrong = try XCTUnwrap(screen.recorder.actions[PINEntryView.failureAction(HomeView.Gate.settings.prompt)])
        tapAnAlert()
        let log = await settles { screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(log, "the log's pad")
        wrong()
        let entries = rig.store.events.compactMap(\.stateChange).filter { $0.hasPrefix(WrongPINPad.kindPrefix) }
        XCTAssertEqual(entries, [WrongPINPad.settings.kind])
    }

    /// A second tap while the first waits is a change of the engine's count, so Home asks again, and taking the alert answers
    /// both. A guard: with a yes or no, the second tap changed nothing Home could see (h3).
    func testASecondTapWhileTheFirstWaitsIsAChange() {
        let engine = makeRig().engine
        tapAnAlert()
        XCTAssertEqual(engine.eventLogOpenRequests, 1)
        tapAnAlert()
        XCTAssertEqual(engine.eventLogOpenRequests, 2)
        XCTAssertTrue(engine.eventLogOpenRequested)
        engine.consumeEventLogOpenRequest()
        XCTAssertFalse(engine.eventLogOpenRequested)
    }

    // MARK: - The rating request

    /// The third calm disarm with the walkthrough due: the rating request goes out only after the walkthrough's button. Red:
    /// it had gone out as the walkthrough came up.
    func testTheRatingRequestWaitsForTheWalkthrough() async throws {
        let rig = try rootRig()
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = false
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        rig.engine.simulateGuidedAccessForTesting(on: false)
        await arm(rig.engine)
        rig.engine.disarm()
        let up = await settles { screen.recorder.actions[GuidedAccessPromptView.doneAction] != nil }
        XCTAssertTrue(up, "the walkthrough: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(rig.engine.ratingRequestPending, "the request waits for it")
        await press(GuidedAccessPromptView.doneAction, on: screen)
        let asked = await settles { !rig.engine.ratingRequestPending }
        XCTAssertTrue(asked, "asked once it has gone")
        XCTAssertTrue(OnboardingState.hasSeenGuidedAccessPrompt, "a control: it is seen")
    }

    /// Guided Access still on at the disarm: no walkthrough, and the rating request goes out when Guided Access ends. A
    /// guard: a wait for a walkthrough that never comes would last for good.
    func testWithGuidedAccessOnAtTheDisarmTheRequestWaitsOnlyForItsEnd() async throws {
        let rig = try rootRig()
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = false
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        rig.engine.simulateGuidedAccessForTesting(on: true)
        await arm(rig.engine)
        rig.engine.disarm()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(screen.recorder.actions[GuidedAccessPromptView.doneAction], "no walkthrough")
        XCTAssertTrue(rig.engine.ratingRequestPending, "not under Guided Access")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let asked = await settles { !rig.engine.ratingRequestPending }
        XCTAssertTrue(asked, "asked once Guided Access ends")
        XCTAssertNil(screen.recorder.actions[GuidedAccessPromptView.doneAction], "and still no walkthrough")
    }

    /// The rating request does not slip in between the log's right answer and the log, and goes out at Back (h6). Red: it
    /// went out as the pad closed.
    func testTheRatingRequestWaitsForTheLogAnAnswerIsAboutToOpen() async throws {
        let held = HeldAnswer(), phase = Phase()
        let (rig, screen) = try faceIDHome(held, phase: phase)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let old = try await padIsUp(.log, held, screen)
        phase.value = .inactive   // as iOS's own prompt has it
        try await Task.sleep(for: .milliseconds(200))
        rig.engine.ratingRequestPending = true
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(rig.engine.ratingRequestPending, "a pad is up")
        held.give(true)
        let closing = await settles { old.isBeingDismissed }
        XCTAssertTrue(closing, "a control: the answered pad is closing")
        phase.value = .active
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(open, "the log opens")
        XCTAssertTrue(rig.engine.ratingRequestPending, "not before the log, nor over it")
        await press(HomeView.eventLogBack, on: screen)
        let asked = await settles { !rig.engine.ratingRequestPending }
        XCTAssertTrue(asked, "asked at Back")
    }

    /// The rating request that waited for a pad goes out once Cancel has closed it. A guard.
    func testTheRatingRequestGoesOutOnceAPadIsCancelled() async throws {
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        try await padIsUp(.log, held, screen)
        rig.engine.ratingRequestPending = true
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(rig.engine.ratingRequestPending, "a pad is up")
        await press("Cancel: " + Self.logGate, on: screen)
        let asked = await settles { !rig.engine.ratingRequestPending }
        XCTAssertTrue(asked, "asked once the pad has gone")
    }

    // MARK: - Two lines in grey

    /// "iCloud backup is off" is plain on Home, a choice and not a fault, and stays orange in the arming list. Red: orange on
    /// Home.
    func testBackupOffIsPlainOnHomeAndOrangeInTheArmingList() async throws {
        let rig = makeRig()
        rig.settings.cloudBackup = false
        let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let line = MonitoringEngine.backupOffNotice
        let shown = await settles { screen.recorder.shown.contains(line) }
        XCTAssertTrue(shown, "the line: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains(HomeView.tintReport(line, warns: false)), "plain on Home")
        XCTAssertFalse(screen.recorder.shown.contains(HomeView.tintReport(line, warns: true)))
        rig.engine.beginArming()
        defer { rig.engine.cancelArming() }
        XCTAssertEqual(ArmCheck.lines(rig.engine.armCheckInput).first { $0.text == line }?.level, .orange, "the arming list's")
    }

    /// The lines on this device's notifications, refused, held back or not registered, are plain until another device has
    /// been seen, and orange from then on. Red: orange at once.
    func testTheNotificationLinesArePlainUntilAnotherDeviceIsSeen() async throws {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = folder }
        for (phone, facts) in [MonitoringEngine.NotificationFacts(authDenied: true),
                               MonitoringEngine.NotificationFacts(registrationFailed: true),
                               MonitoringEngine.NotificationFacts(timeSensitiveOff: true, soundsOff: true)].enumerated() {
            // A log of its own: in the test's one folder the second phone would find the other device the first had seen.
            EventStore.rootOverrideForTesting = folder.appendingPathComponent("phone-\(phone)", isDirectory: true)
            let rig = makeRig()
            rig.settings.notifyOtherDevices = true
            let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
            try await Task.sleep(for: .milliseconds(500))   // Home's own read of iOS's answer, at its appearance
            rig.engine.setNotificationFactsForTesting(facts)
            let line = try XCTUnwrap(rig.engine.notificationNotice)
            let plain = await settles { screen.recorder.shown.contains(HomeView.tintReport(line, warns: false)) }
            XCTAssertTrue(plain, "plain, no other device seen: \(line)")
            let at = Date().addingTimeInterval(-60)
            let copy = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                             sourceDevice: "iPhone Air", cloudRevision: 2)
            rig.engine.cloudFetchForTesting = { _ in ([copy], true) }
            await rig.engine.pullForHome()   // the way another device's record comes in
            XCTAssertTrue(rig.store.events.contains { $0.id == copy.id }, "a control: the pull brought it")
            let orange = await settles { screen.recorder.shown.contains(HomeView.tintReport(line, warns: true)) }
            XCTAssertTrue(orange, "orange once one has: \(line)")
            screen.close()
        }
    }

    /// VoiceOver hears which it is: the notifications line begins with "Warning" where it is drawn in orange, and is read as it
    /// stands where it is plain (full-115; the word approved by the owner, 2026-12-22). Red: the same words in both cases, told
    /// apart by the colour alone.
    func testTheNotificationsLineIsSpokenAsAWarningWhereItIsOrange() async throws {
        let rig = makeRig()
        rig.settings.notifyOtherDevices = true
        let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(500))   // Home's own read of iOS's answer, at its appearance
        rig.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(authDenied: true))
        let line = try XCTUnwrap(rig.engine.notificationNotice)
        let plain = await settles { screen.recorder.shown.contains("Spoken: " + line) }
        XCTAssertTrue(plain, "no other device seen, as it stands: \(screen.recorder.shown)")
        let at = Date().addingTimeInterval(-60)
        let copy = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                         sourceDevice: "iPhone Air", cloudRevision: 2)
        rig.engine.cloudFetchForTesting = { _ in ([copy], true) }
        await rig.engine.pullForHome()
        let warns = await settles { screen.recorder.shown.contains("Spoken: Warning: " + line) }
        XCTAssertTrue(warns, "once one has: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains(HomeView.tintReport(line, warns: true)), "a control: in orange")
        XCTAssertFalse(screen.recorder.shown.contains("Spoken: " + line), "not both")
    }

    /// Asked for once and kept: while a notifications line is up, Home drawn again and again searches the log for another
    /// device no more (full-45). Red: each drawing read the Keychain and went through the log.
    func testDrawingHomeAgainDoesNotSearchTheLogForAnotherDevice() async throws {
        let rig = makeRig()
        rig.settings.notifyOtherDevices = true
        let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(500))   // Home's own read of iOS's answer, at its appearance
        rig.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(authDenied: true))
        let line = try XCTUnwrap(rig.engine.notificationNotice)
        let up = await settles { screen.recorder.shown.contains(HomeView.tintReport(line, warns: false)) }
        XCTAssertTrue(up, "a control: the line is up")
        let searched = rig.engine.otherDeviceSearchesForTesting
        for _ in 0..<10 {
            rig.engine.objectWillChange.send()   // as each of Test Sensors' readings does over Home
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(rig.engine.otherDeviceSearchesForTesting, searched)
    }

    /// A guard: each refresh of iOS's answers, as at every return to Malinois, asks the log again, so that what Home keeps is
    /// never older than that (full-45).
    func testARefreshAsksTheLogAgainForAnotherDevice() async throws {
        let rig = makeRig()
        XCTAssertFalse(rig.engine.otherDeviceKnown, "a control: none in the log")
        let at = Date().addingTimeInterval(-60)
        rig.store.merge([Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                               sourceDevice: "iPhone Air", cloudRevision: 2)])   // by no pull
        XCTAssertFalse(rig.engine.otherDeviceKnown, "a control: nothing told the engine")
        await rig.engine.refreshNotificationHealth()
        XCTAssertTrue(rig.engine.otherDeviceKnown)
    }

    /// The log read only at the unlock, after a launch before it: a record of another device in it makes the line a warning
    /// from then on, with nothing else asking (full-45).
    func testAnotherDeviceInALogReadAtTheUnlockIsKnownThen() async throws {
        let at = Date().addingTimeInterval(-60)
        let first = EventStore()
        first.merge([Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                           sourceDevice: "iPhone Air", cloudRevision: 2)])
        first.drainIOForTesting()
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log)   // sealed
        let locked = Count()
        locked.value = 1
        let store = EventStore(protectedDataAvailable: { locked.value == 0 })
        XCTAssertTrue(store.isWaitingForUnlock, "a control: the log waits for the unlock")
        let rig = makeRig(store: store)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(rig.engine.otherDeviceKnown, "a control: nothing read yet")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log)
        locked.value = 0
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let known = await settles { rig.engine.otherDeviceKnown }
        XCTAssertTrue(known, "known once the log is read (waiting: \(store.isWaitingForUnlock))")
    }

    /// iCloud backup switched off by a settings reset, which could not read the switch, is a warning on Home, in that launch and
    /// the next, until the owner has switched it on; switched off after that, it is the owner's choice. A reset that could read
    /// the switch as off leaves it plain (full-215). Red: plain each time, as if the owner had chosen it.
    func testBackupThatASettingsResetSwitchedOffIsAWarningUntilTheOwnerSwitchesItOn() async throws {
        let key = "com.malinois.settings"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(key + ".corrupt-") }
                .forEach { UserDefaults.standard.removeObject(forKey: $0) }
            UserDefaults.standard.removeObject(forKey: AppSettings.resetPendingKey)
            UserDefaults.standard.removeObject(forKey: AppSettings.backupOffByResetKey)
        }
        let line = MonitoringEngine.backupOffNotice
        func home(_ settings: AppSettings, warns: Bool, _ what: String) async throws {
            XCTAssertFalse(settings.cloudBackup, "a control: backup is off, \(what)")
            let screen = try layOut(homeContent(makeRig(settings: settings)).environment(\.scenePhase, .active))
            defer { screen.close() }
            let shown = await settles { screen.recorder.shown.contains(line) }
            XCTAssertTrue(shown, "the line, \(what): \(screen.recorder.shown)")
            XCTAssertEqual(screen.recorder.shown.contains(HomeView.tintReport(line, warns: true)), warns, "a warning, \(what)")
            XCTAssertEqual(screen.recorder.shown.contains(HomeView.tintReport(line, warns: false)), !warns, "plain, \(what)")
            // Read with "Warning" where it is orange (full-115; the owner, 2026-12-22). Red: as it stands, each time.
            XCTAssertEqual(screen.recorder.shown.contains("Spoken: Warning: " + line), warns, "read as a warning, \(what)")
            XCTAssertEqual(screen.recorder.shown.contains("Spoken: " + line), !warns, "read as it stands, \(what)")
        }
        UserDefaults.standard.set(Data("damaged".utf8), forKey: key)
        try await home(AppSettings.load(), warns: true, "at the reset")
        let next = AppSettings.load()
        try await home(next, warns: true, "at the next launch")
        next.cloudBackup = true
        next.save()
        next.cloudBackup = false
        next.save()
        try await home(next, warns: false, "switched on and off again by the owner")
        try await home(AppSettings.load(), warns: false, "at the launch after that")
        UserDefaults.standard.set(Data(#"{"cloudBackup": false}"#.utf8), forKey: key)
        try await home(AppSettings.load(), warns: false, "off before the reset, as the damaged settings still say")
    }

    // MARK: - An alert and the Guided Access walkthrough (full-217, f5d4)

    /// An alert tapped while the walkthrough is up over Home leads to the log once the walkthrough's button is pressed: the PIN
    /// screen comes, and its right answer opens the log. Red: Home took it at once, the PIN screen took the walkthrough's place, and
    /// after a right answer the walkthrough was back and the log was not.
    func testAnAlertUnderTheWalkthroughLeadsToTheLogOnceItHasGone() async throws {
        try await alertAndWalkthrough("tapped under it", tapWhileArmed: false)
    }

    /// The same for an alert that waits when the disarm raises the walkthrough (f5d4, a stated limit in 1.16). Red: as above.
    func testAnAlertWaitingWhenTheWalkthroughComesUpLeadsToTheLogOnceItHasGone() async throws {
        try await alertAndWalkthrough("waiting at the disarm", tapWhileArmed: true)
    }

    private func alertAndWalkthrough(_ way: String, tapWhileArmed: Bool) async throws {
        let rig = try rootRig()
        let held = HeldAnswer()
        faceIDOn(rig.settings, held)
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = false
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        rig.engine.simulateGuidedAccessForTesting(on: false)
        await arm(rig.engine)
        if tapWhileArmed { tapAnAlert() }
        rig.engine.disarm()
        let up = await settles { screen.recorder.actions[GuidedAccessPromptView.doneAction] != nil }
        XCTAssertTrue(up, "the walkthrough, an alert \(way): \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(700))   // up for good
        if !tapWhileArmed { tapAnAlert() }
        try await Task.sleep(for: .milliseconds(700))
        print("Item290HomeTests: an alert \(way): \(rig.engine.eventLogOpenRequested ? "it waits" : "Home has taken it"), Face ID "
              + "\(held.asked.isEmpty ? "not asked" : "asked") under the walkthrough, which shows \(screen.recorder.shown)")
        XCTAssertNotNil(screen.recorder.actions[GuidedAccessPromptView.doneAction], "a control: the walkthrough is still up")
        await press(GuidedAccessPromptView.doneAction, on: screen)
        let asked = await settles { held.reply != nil && screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(asked, "\(way): the log's PIN screen: \(screen.recorder.shown)")
        try await Task.sleep(for: .seconds(1))   // the pad up for good
        held.give(true)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(open, "\(way): the log: \(screen.recorder.shown)")
    }

    // MARK: - The journal's damage, until the Event Log was opened (full-180)

    /// A damaged journal was said for one start, which can be one that nobody saw: a silent push's. It is said at every later
    /// start too, though the damaged line has gone meanwhile, and looking at Home uses nothing up. Red: the next start says
    /// nothing.
    func testTheJournalsDamageIsSaidAtTheNextStartToo() async throws {
        try plantADamagedJournal()
        let first = EventStore()
        XCTAssertTrue(first.journalNotReadInFull, "a control: found at the start")
        first.add(Self.trip())   // its save drops the damaged line
        let dropped = await settles { !self.journalIsDamaged }
        XCTAssertTrue(dropped, "a control: the line has gone")
        for start in 2...3 {
            let rig = makeRig()
            XCTAssertTrue(rig.store.journalNotReadInFull, "still said at start \(start)")
            let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
            let said = await settles { screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
            XCTAssertTrue(said, "on Home, at start \(start)")
            try await Task.sleep(for: .seconds(1.5))   // somebody reads it
            screen.close()
        }
    }

    /// The owner reads Home and opens the Event Log, behind its gate: the line goes, for the starts to come too. The gate alone,
    /// closed with Cancel, takes nothing away. Red: it stays as long as Malinois runs.
    func testTheJournalsDamageGoesOnceTheLogWasOpenedFromHome() async throws {
        try plantADamagedJournal()
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        let said = await settles { screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
        XCTAssertTrue(said, "a control: Home says it")
        try await Task.sleep(for: .seconds(1.5))
        await press(HomeView.eventLogAction, on: screen)
        try await padIsUp(.log, held, screen)
        await press("Cancel: " + Self.logGate, on: screen)
        try await nothingIsOver(screen)
        XCTAssertTrue(rig.store.journalNotReadInFull, "Cancel takes nothing away")
        held.reply = nil
        try await openTheLogFromHome(held, screen)
        await press(HomeView.eventLogBack, on: screen)
        let gone = await settles { !screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
        XCTAssertTrue(gone, "the owner has opened the log")
        rig.store.add(Self.trip())   // its save drops the damaged line, which was said
        let dropped = await settles { !self.journalIsDamaged }
        XCTAssertTrue(dropped, "a control: the line has gone")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(rig.store.journalNotReadInFull, "not said a second time as it is dropped")
        XCTAssertFalse(EventStore().journalNotReadInFull, "nor at the next start")
    }

    /// A tapped alert opens the log before Home could show anything, tapped as Malinois starts or a moment after Home came: the line is
    /// there when the owner comes back to Home, and goes with the next opening. Red: that opening takes nothing away.
    func testALogOpenedByAnAlertBeforeHomeCouldShowTheDamageLeavesIt() async throws {
        for way in ["at the start", "a moment later"] {
            try plantADamagedJournal()
            let held = HeldAnswer(), rig = makeRig()
            faceIDOn(rig.settings, held)
            if way == "at the start" { tapAnAlert() }
            let screen = try layOut(homeContent(rig).environment(\.scenePhase, .active))
            defer { screen.close() }
            if way == "a moment later" {
                let came = await settles { screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
                XCTAssertTrue(came, "a control: Home")
                tapAnAlert()
            }
            try await padIsUp(.log, held, screen, way)
            try await Task.sleep(for: .seconds(1.5))
            held.give(true)
            let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(opened, "\(way): a control, the log")
            await press(HomeView.eventLogBack, on: screen)
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertTrue(screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice), "\(way): Home hadn't shown it yet")
            try await openTheLogFromHome(held, screen)
            await press(HomeView.eventLogBack, on: screen)
            let gone = await settles { !screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
            XCTAssertTrue(gone, "\(way): the next opening takes it away")
        }
    }

    /// Damage found while the log is open is news: Home says it on the way back, though the log is open, and the next opening takes
    /// it away. Red: the line had not gone before.
    func testDamageFoundWhileTheLogIsOpenIsSaidAfterwards() async throws {
        try plantADamagedJournal()
        let held = HeldAnswer()
        let (rig, screen) = try faceIDHome(held)
        defer { screen.close() }
        try await Task.sleep(for: .seconds(1.5))
        try await openTheLogFromHome(held, screen)
        XCTAssertFalse(rig.store.journalNotReadInFull, "the first damage was seen")
        rig.store.add(Self.trip())   // the old line is dropped
        let dropped = await settles { !self.journalIsDamaged }
        XCTAssertTrue(dropped, "a control: the old line has gone")
        rig.store.drainIOForTesting()
        try plantADamagedJournal()   // a line of the same bytes, and new damage all the same
        rig.store.add(Self.trip())
        let found = await settles { rig.store.journalNotReadInFull }
        XCTAssertTrue(found, "said again")
        await press(HomeView.eventLogBack, on: screen)
        let said = await settles { screen.recorder.shown.contains(HomeView.journalNotReadInFullNotice) }
        XCTAssertTrue(said, "on Home")
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(rig.store.journalNotReadInFull, "the visit it came in, now over, takes nothing away")
        try await openTheLogFromHome(held, screen)
        XCTAssertFalse(rig.store.journalNotReadInFull, "the next opening does")
    }

    private static func trip() -> Event {
        let at = Date()
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    private func journal() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("events.journal")
    }

    /// A line that ended and is no record, as the only one in the journal.
    private func plantADamagedJournal() throws { try Data("damaged\n".utf8).write(to: journal()) }

    private var journalIsDamaged: Bool {
        (try? Data(contentsOf: journal())).map { EventStore.journalSkipsALineThatEnded($0) } ?? false
    }

    /// Home's Event Log button, the pad's right answer, and the log.
    private func openTheLogFromHome(_ held: HeldAnswer, _ screen: Screen) async throws {
        await press(HomeView.eventLogAction, on: screen)
        try await padIsUp(.log, held, screen)
        held.give(true)
        let opened = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(opened, "the log: \(screen.recorder.shown)")
    }

    // MARK: - Helpers

    /// iOS's answer to a PIN screen's request, given when the test says.
    private final class HeldAnswer {
        var reply: (@Sendable (Bool) -> Void)?
        /// Every request made, answered or not, the oldest first.
        var asked: [@Sendable (Bool) -> Void] = []

        func give(_ ok: Bool) {
            let reply = self.reply
            self.reply = nil
            reply?(ok)
        }
    }

    private final class Count { var value = 0 }

    /// The app's scene phase, set by the test.
    private final class Phase: ObservableObject {
        @Published var value: ScenePhase = .active
    }

    private struct PhaseHost<Content: View>: View {
        @ObservedObject var phase: Phase
        let content: Content
        var body: some View { content.environment(\.scenePhase, phase.value) }
    }

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let entitlements: ProEntitlements
    }

    private func makeRig(settings: AppSettings = AppSettings(alarm: true),
                         store: EventStore = EventStore()) -> Rig {
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let cloud = CloudExfiltrator()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, store: store, settings: settings, cloud: cloud, entitlements: entitlements)
    }

    private func homeContent(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
            .environmentObject(rig.entitlements)
            .environmentObject(CameraController())   // as the app hands its screens one (the Debug rows read it)
    }

    /// Home with Face ID unlock on and tied to the faces enrolled, iOS's answers given when the test says.
    private func faceIDHome(_ held: HeldAnswer, phase: Phase = Phase()) throws -> (Rig, Screen) {
        let rig = makeRig()
        faceIDOn(rig.settings, held)
        return (rig, try layOut(PhaseHost(phase: phase, content: homeContent(rig))))
    }

    /// Face ID unlock on in `settings` and tied to the faces enrolled, iOS's answers given when the test says.
    private func faceIDOn(_ settings: AppSettings, _ held: HeldAnswer) {
        KeychainService.resetAttempts()
        settings.biometricUnlock = true
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = true
        BiometricBinding.bindingReadForTesting = { (errSecSuccess, Self.enrolled) }
        PINScreenAuthentication.evaluateForTesting = { _, reply in
            held.reply = reply
            held.asked.append(reply)
        }
    }

    /// The app from its root, with a PIN, two calm disarms behind it and no countdown. Skips only when the build has no
    /// Keychain entitlement.
    private func rootRig() throws -> Rig {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"), "the PIN was set")
        UserDefaults.standard.set(2, forKey: MonitoringEngine.calmDisarmsKey)
        let rig = makeRig()
        rig.settings.gracePeriodSeconds = 0
        return rig
    }

    private func root(_ rig: Rig) -> some View {
        RootView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
            .environmentObject(rig.entitlements)
            .environmentObject(CameraController())
            .environment(\.scenePhase, .active)
    }

    private func arm(_ engine: MonitoringEngine) async {
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        let armed = await settles { engine.state == .armed }
        XCTAssertTrue(armed, "armed (\(engine.state))")
    }

    /// A tamper alert's notification tapped, as the app's delegate hands it on.
    private func tapAnAlert() { RemotePushCoordinator.shared.onOpenEventLog?() }

    private func press(_ label: String, on screen: Screen) async {
        let offered = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(offered, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
    }

    /// What is presented over Home, once its opening has ended.
    private func cover(_ screen: Screen) async throws -> UIViewController {
        let ready = await settles {
            guard let top = screen.host.presentedViewController else { return false }
            return top.viewIfLoaded?.window === screen.window && !top.isBeingPresented && !top.isBeingDismissed
                && top.transitionCoordinator == nil
        }
        XCTAssertTrue(ready, "nothing settled over Home: \(screen.recorder.shown)")
        return try XCTUnwrap(screen.host.presentedViewController)
    }

    /// `gate`'s pad, up and waiting for Face ID (Settings' and ARM's never ask).
    @discardableResult
    private func padIsUp(_ gate: HomeView.Gate, _ held: HeldAnswer, _ screen: Screen, _ what: String = "",
                         file: StaticString = #filePath, line: UInt = #line) async throws -> UIViewController {
        let up = await settles { held.reply != nil && screen.recorder.shown.contains(gate.prompt) }
        XCTAssertTrue(up, "\(what) \(gate.prompt), asking Face ID: \(screen.recorder.shown)", file: file, line: line)
        return try await cover(screen)
    }

    /// Nothing is over Home any more.
    private func nothingIsOver(_ screen: Screen, _ what: String = "", file: StaticString = #filePath,
                               line: UInt = #line) async throws {
        let gone = await settles { screen.host.presentedViewController == nil }
        XCTAssertTrue(gone, "\(what): still over Home: \(screen.recorder.shown)", file: file, line: line)
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports.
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

    private func layOut<V: View>(_ view: V, size: CGSize = CGSize(width: 402, height: 874)) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
