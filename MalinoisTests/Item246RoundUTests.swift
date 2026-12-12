//
//  Item246RoundUTests.swift
//  MalinoisTests
//
//  BACKLOG item 246, round u: a crash at PIN setup on an App Store user's iPhone (1.12 (87), an iPhone 16 on iOS 26.6,
//  2026-11-14). While an animation ran, SwiftUI's background render thread built the PIN pad's rows of keys, and
//  Swift 6's main-thread check at the start of the row builder stopped the app (Apple's FB20692404). A closure written
//  in a view is main-actor code, and SwiftUI stores the builders of loops, geometry readers and timelines and may call
//  them on that thread. These tests call the pad's loop builders off the main thread, as that thread does, and go
//  through the flow the crash interrupted, from a first PIN to its confirmation, on a short screen at a large text
//  size, with each key of each pad there to press. The rule that no builder SwiftUI stores and calls while it renders
//  is written as main-actor code, over the app's code, is the release gate's since 1.15 (the static rules,
//  `tools/release/lib/static_rules.py`, render-builders-sendable; BACKLOG item 265's base line 3), which also fails
//  where the sources are absent instead of passing there.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// A loop's builder, called for each of its items on the calling thread, as SwiftUI's render thread calls it while it
/// builds a loop's rows (item 246).
private protocol LoopRowBuilder {
    func buildEveryRow() -> [Any]
}

extension ForEach: LoopRowBuilder {
    fileprivate func buildEveryRow() -> [Any] { data.map { content($0) } }
}

/// A value handed to another thread by a test that touches it nowhere else meanwhile.
private final class Handed<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
final class Item246RoundUTests: XCTestCase {

    private static let shortScreen = CGSize(width: 375, height: 667)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem246")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The pad's builders, off the main thread

    /// The crash: the pad's loop builders, called off the main thread as SwiftUI's render thread called the row builder
    /// while an animation ran. Every pad the app shows: the setup's, with a slot for each digit, at both lengths, and
    /// the entry's, concealed and scrambled, with ✓ and without. Before the fix, the first builder called stops the
    /// test process, as it stopped the app.
    func testThePINPadsLoopBuildersRunOffTheMainThread() {
        let pads = [Handed<Any>(PINPad(digits: .constant("12"), maxLength: 4).body),
                    Handed<Any>(PINPad(digits: .constant("12"), maxLength: 6).body),
                    Handed<Any>(PINPad(digits: .constant("123"), maxLength: 6, conceal: true, scramble: true).body),
                    Handed<Any>(PINPad(digits: .constant("123"), maxLength: 6, conceal: true, scramble: true,
                                       autoSubmitLength: 4).body)]
        for (number, pad) in pads.enumerated() {
            let built = Self.offTheMainThread { Self.buildLoopRows(in: pad.value) }
            XCTAssertNotNil(built, "pad \(number): its builders did not finish off the main thread")
        }
    }

    /// The walk the test above relies on reaches a loop inside a body and builds its rows: a loop whose builder may
    /// run anywhere, two rows.
    func testTheWalkReachesALoopsRowsInsideABody() {
        let body = Handed<Any>(VStack { ForEach(["a", "b"], id: \.self) { @Sendable in Text($0) } }.padding())
        XCTAssertEqual(Self.offTheMainThread { Self.buildLoopRows(in: body.value) }, 2)
    }

    // MARK: - The flow the crash interrupted

    /// A first PIN through to its confirmation, as each of the user's five tries began before the crash: four digits,
    /// the move to "Confirm your PIN" with its animation, the same four digits, the PIN saved. On a short screen at a
    /// large text size, where the setup screen scrolls, as the crash's stack shows it did there.
    func testAFirstPINGoesThroughToItsConfirmationOnAShortScreenAtALargeTextSize() async throws {
        let saved = SavedPIN(), done = TestFlag()
        let screen = try layOut(PINSetupView(savePIN: { saved.pin = $0; return true }, onDone: { done.value = true })
                                    .dynamicTypeSize(.accessibility2),
                                size: Self.shortScreen)
        defer { screen.close() }
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        await enter("7394", on: screen)
        let finished = await settles { done.value }
        XCTAssertTrue(finished, "the PIN was not taken through its confirmation")
        XCTAssertEqual(saved.pin, "7394")
    }

    /// Every key of every pad is there to press: the ten digits and ⌫, with ✓ where the entry pad waits for it.
    func testEachPadShowsEveryKey() async throws {
        let digits = (0...9).map { "PIN key \($0)" }
        let pads: [(PINPad, [String])] = [
            (PINPad(digits: .constant(""), maxLength: 4), digits + ["PIN key ⌫"]),
            (PINPad(digits: .constant(""), maxLength: 6, conceal: true, scramble: true), digits + ["PIN key ⌫", "PIN key ✓"]),
            (PINPad(digits: .constant(""), maxLength: 6, conceal: true, autoSubmitLength: 4), digits + ["PIN key ⌫"])]
        for (pad, keys) in pads {
            let screen = try layOut(pad, size: Self.shortScreen)
            defer { screen.close() }
            let up = await settles { keys.allSatisfy { screen.recorder.actions[$0] != nil } }
            XCTAssertTrue(up, "keys: \(screen.recorder.actions.keys.sorted())")
            XCTAssertNil(screen.recorder.actions["PIN key "], "an empty place is not a key")
            if !keys.contains("PIN key ✓") { XCTAssertNil(screen.recorder.actions["PIN key ✓"]) }
        }
    }

    /// Six places for dots are enough: no pad takes more digits than that (the setup's lengths, the entry pad's 6).
    func testNoPadTakesMoreDigitsThanItHasPlacesForDots() {
        XCTAssertEqual(PINPad.maxDots, 6)
        XCTAssertLessThanOrEqual(PINSetupView.allowedLengths.max() ?? .max, PINPad.maxDots)
    }

    // MARK: - The app's own builders

    /// A loop of the app's own makes its rows wherever SwiftUI asks, and builds their content on the main thread: its
    /// builder, called off the main thread, makes the rows, by a list's order and by items' own identity; laid out, the
    /// rows show.
    func testTheAppsLoopMakesItsRowsAnywhereAndBuildsThemOnTheMainThread() async throws {
        let byOrder = MainActorForEach(["a", "b"], id: \.self) { Text($0).reportedOnScreen($0) }
        let byIdentity = MainActorForEach([SensorType.motion, .power, .proximity]) { Text($0.rawValue) }
        let bodies = [Handed<Any>(byOrder.body), Handed<Any>(byIdentity.body)]
        XCTAssertEqual(bodies.map { body in Self.offTheMainThread { Self.buildLoopRows(in: body.value) } }, [2, 3])
        let screen = try layOut(VStack { byOrder }, size: Self.shortScreen)
        defer { screen.close() }
        let shown = await settles { screen.recorder.shown.contains("a") && screen.recorder.shown.contains("b") }
        XCTAssertTrue(shown, "rows: \(screen.recorder.shown)")
    }

    /// A geometry reader of the app's own builds its content on the main thread from the size it is given: laid out in
    /// a window of a known width, its content shows that width.
    func testTheAppsGeometryReaderGivesItsContentTheSize() async throws {
        let screen = try layOut(MainActorGeometryReader { size in
            Text("width \(Int(size.width))").reportedOnScreen("width \(Int(size.width))")
        }, size: Self.shortScreen)
        defer { screen.close() }
        let shown = await settles { screen.recorder.shown.contains("width 375") }
        XCTAssertTrue(shown, "shown: \(screen.recorder.shown)")
    }

    /// A timeline of the app's own builds each page on the main thread from its date: laid out, its page shows.
    func testTheAppsTimelineShowsItsPage() async throws {
        let screen = try layOut(MainActorTimelineView(.periodic(from: .now, by: 1)) { date in
            Text("page").reportedOnScreen(date > .distantPast ? "page" : "no date")
        }, size: Self.shortScreen)
        defer { screen.close() }
        let shown = await settles { screen.recorder.shown.contains("page") }
        XCTAssertTrue(shown, "shown: \(screen.recorder.shown)")
    }

    // MARK: - Helpers

    /// The PIN the setup saved.
    private final class SavedPIN { var pin: String? }

    /// Types `pin` on the laid-out pad, key by key, as a finger would.
    private func enter(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) {
            let label = "PIN key " + digit
            let up = await settles { screen.recorder.actions[label] != nil }
            XCTAssertTrue(up, "no key \(digit) on the pad")
            screen.recorder.actions[label]?()
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Runs `work` on a thread of its own, not the main one, and waits up to ten seconds for it, as SwiftUI's render
    /// thread runs a builder; nil when it has not finished.
    nonisolated private static func offTheMainThread(_ work: @escaping @Sendable () -> Int) -> Int? {
        let done = DispatchSemaphore(value: 0)
        let result = Handed<Int?>(nil)
        let thread = Thread {
            result.value = work()
            done.signal()
        }
        thread.start()
        return done.wait(timeout: .now() + 10) == .success ? result.value : nil
    }

    /// Calls the builder of every loop in `value` for every item, and of every loop in what those build, on the
    /// calling thread; the rows it built. Structures, enumerations, tuples and optionals are walked, objects are not: a
    /// binding's or a state's storage is an object, and none of a view's own code lives in one.
    nonisolated private static func buildLoopRows(in value: Any, depth: Int = 0) -> Int {
        guard depth < 80 else { return 0 }
        var built = 0
        if let loop = value as? LoopRowBuilder {
            for row in loop.buildEveryRow() { built += 1 + buildLoopRows(in: row, depth: depth + 1) }
        }
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle != .class else { return built }
        for child in mirror.children { built += buildLoopRows(in: child.value, depth: depth + 1) }
        return built
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports, so a test can press its
    /// buttons through their reported actions (item 122's pattern).
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        /// Whatever the screen still has up goes with it.
        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V, size: CGSize) throws -> Screen {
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
