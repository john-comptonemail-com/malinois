//
//  Item265FaceIDReadTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 4 (docs/design/arming-share-settings.md, section 4; ADR 0115, beside ADR 0056): the read
//  of Face ID unlock's binding tells five answers apart. The phone's protected data not available is sealed for now,
//  whatever the Keychain answered, and so is the Keychain's "interaction not allowed": the setting and the binding stay,
//  the pad offers nothing and says nothing, and that pad may try once more when the data becomes available (at once if it
//  already is). Not found and empty turn the unlock off, as before. Any other failure is lasting: no offer, no deletion,
//  the setting on, W26 on the pad. The seam is on the binding's read alone. Written before the change, red at that commit.
//

import LocalAuthentication
import Security
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// A pad's request as the retry sees it, counting what is asked of it.
@MainActor
final class Item265RequestDouble: BiometricRequesting {
    var isOut = false
    private(set) var cancels = 0
    func cancel() { cancels += 1; isOut = false }
}

@MainActor
final class Item265FaceIDReadTests: XCTestCase {
    nonisolated private static let enrolled = Data("faces".utf8)
    static let lastingWords = "Face ID unlock can't be checked on this iPhone right now. Enter your PIN. Turning Face ID "
        + "unlock off and on in Settings may set it up again."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265FaceID")
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = true
    }

    override func tearDown() {
        BiometricBinding.canEvaluateForTesting = nil
        BiometricBinding.stateForTesting = nil
        BiometricBinding.protectedDataAvailableForTesting = nil
        BiometricBinding.bindingReadForTesting = nil
        KeychainService.clearEnrolledBiometricState()
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A settings object with the unlock on, its binding read answering `status` (and `data` on a success).
    private func optedIn(_ status: OSStatus, data: Data? = nil) -> AppSettings {
        let settings = AppSettings(alarm: true)
        settings.biometricUnlock = true
        BiometricBinding.bindingReadForTesting = { (status, data) }
        return settings
    }

    private func check(_ settings: AppSettings) -> BiometricBinding.Verdict {
        BiometricBinding.checkBeforeOffer(context: LAContext(), settings: settings)
    }

    // MARK: - (a) The five answers

    /// "Interaction not allowed" with the protected data available: sealed for now, the unlock on, the binding not
    /// cleared, no offer and no caption. Red: off and deleted.
    func testASealedReadLeavesTheUnlockAlone() throws {
        try KeychainTestEntitlement.require()
        KeychainService.clearEnrolledBiometricState()   // none that an earlier test left stands for this one (f6p3)
        XCTAssertTrue(KeychainService.recordEnrolledBiometricState(Self.enrolled), "a control")
        let settings = optedIn(errSecInteractionNotAllowed)
        XCTAssertEqual(check(settings), .sealed)
        XCTAssertTrue(settings.biometricUnlock, "the unlock still on")
        BiometricBinding.bindingReadForTesting = nil
        XCTAssertEqual(KeychainService.enrolledBiometricState, Self.enrolled, "the binding still there")
        XCTAssertEqual(BiometricKind.faceID.bindingCaption(for: .sealed), "", "no caption")
    }

    /// The protected data not available outranks "not found" (-41): sealed, the unlock on. Red: off.
    func testProtectedDataNotAvailableIsSealedWhateverTheKeychainSaid() {
        BiometricBinding.protectedDataAvailableForTesting = false
        let settings = optedIn(errSecItemNotFound)
        XCTAssertEqual(check(settings), .sealed)
        XCTAssertTrue(settings.biometricUnlock)
    }

    /// Any other failure while the protected data is available is lasting: no offer, the setting on, the binding not
    /// deleted, W26 on the pad; Settings' switch turned off and on then binds afresh. Red: off and deleted.
    func testALastingFailureShowsItsCaptionAndDeletesNothing() throws {
        try KeychainTestEntitlement.require()
        KeychainService.clearEnrolledBiometricState()   // as above
        XCTAssertTrue(KeychainService.recordEnrolledBiometricState(Self.enrolled), "a control")
        let settings = optedIn(errSecIO)
        XCTAssertEqual(check(settings), .lasting)
        XCTAssertTrue(settings.biometricUnlock, "the setting on")
        XCTAssertEqual(BiometricKind.faceID.bindingCaption(for: .lasting), Self.lastingWords, "W26")
        BiometricBinding.bindingReadForTesting = nil
        XCTAssertEqual(KeychainService.enrolledBiometricState, Self.enrolled, "not deleted")
        BiometricBinding.setUnlock(false, settings: settings)
        BiometricBinding.setUnlock(true, settings: settings)
        XCTAssertEqual(check(settings), .bound, "off and on bind afresh")
    }

    /// Not found and empty turn the unlock off, as before; a changed set too; bound is offered (controls).
    func testNotFoundEmptyChangedAndBoundAsBefore() {
        var settings = optedIn(errSecItemNotFound)
        XCTAssertEqual(check(settings), .unbound)
        XCTAssertFalse(settings.biometricUnlock)
        settings = optedIn(errSecSuccess, data: Data())
        XCTAssertEqual(check(settings), .unbound)
        XCTAssertFalse(settings.biometricUnlock)
        settings = optedIn(errSecSuccess, data: Data("other faces".utf8))
        XCTAssertEqual(check(settings), .changed)
        XCTAssertFalse(settings.biometricUnlock)
        settings = optedIn(errSecSuccess, data: Self.enrolled)
        XCTAssertEqual(check(settings), .bound)
        XCTAssertTrue(settings.biometricUnlock)
    }

    /// After a sealed read the next arm adds no "Face ID unlock" entry, as nothing changed. Red: switched off.
    func testNoFaceIDEntryAtTheNextArmAfterASealedRead() {
        let phone = Item265ArmingRig.phone { $0.biometricUnlock = true; $0.enabledSensors = [.touch, .motion] }
        Item265ArmingRig.arm(phone)
        phone.engine.disarm()
        BiometricBinding.bindingReadForTesting = { (errSecInteractionNotAllowed, nil) }
        _ = BiometricBinding.checkBeforeOffer(context: LAContext(), settings: phone.settings)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        let off = Event.protectionChangeKind("biometricUnlock", on: false)
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == off }, "no \"Face ID unlock\" switched-off entry")
    }

    // MARK: - (b) The one retry

    /// The retry's rule, each input (-50): only while still waiting (no key, cancel, departure, background or other
    /// gate since), not yet retried, with the protected data available and no offer out. Red: never.
    func testTheRetrysRule() {
        XCTAssertTrue(SealedReadRetry.mayRetry(waiting: true, alreadyRetried: false, protectedDataAvailable: true, offerOut: false))
        XCTAssertFalse(SealedReadRetry.mayRetry(waiting: false, alreadyRetried: false, protectedDataAvailable: true, offerOut: false))
        XCTAssertFalse(SealedReadRetry.mayRetry(waiting: true, alreadyRetried: true, protectedDataAvailable: true, offerOut: false))
        XCTAssertFalse(SealedReadRetry.mayRetry(waiting: true, alreadyRetried: false, protectedDataAvailable: false, offerOut: false))
        XCTAssertFalse(SealedReadRetry.mayRetry(waiting: true, alreadyRetried: false, protectedDataAvailable: true, offerOut: true))
    }

    /// Protected data becoming available while the same pad is up: one offer; a second notice, no second. Red: none.
    func testTheDataBecomingAvailableOffersOnce() {
        let retry = SealedReadRetry()
        let request = Item265RequestDouble()
        var offers = 0
        retry.arm()
        retry.protectedDataAvailable(request: request, available: true) { offers += 1 }
        retry.protectedDataAvailable(request: request, available: true) { offers += 1 }
        XCTAssertEqual(offers, 1, "one retry")
        XCTAssertEqual(request.cancels, 0)
    }

    /// Already available by the time the pad listens: the one retry at once (-41). Red: none.
    func testDataAlreadyAvailableWhenThePadListensRetriesAtOnce() {
        let retry = SealedReadRetry()
        var offers = 0
        retry.arm()
        retry.listen(request: Item265RequestDouble(), available: true) { offers += 1 }
        XCTAssertEqual(offers, 1)
    }

    /// An offer already out: no second offer, and it is not cancelled (-50). A gate replaced, a key typed, a cancel, the
    /// pad gone or the app in the background by then: no offer (controls of the retry's end).
    func testAnOfferOutIsNotCancelledAndAnEndedRetryOffersNothing() {
        let retry = SealedReadRetry()
        let request = Item265RequestDouble()
        request.isOut = true
        var offers = 0
        retry.arm()
        retry.protectedDataAvailable(request: request, available: true) { offers += 1 }
        XCTAssertEqual(offers, 0, "no second offer")
        XCTAssertEqual(request.cancels, 0, "the offer out is not cancelled")
        let ended = SealedReadRetry()
        ended.arm()
        ended.drop()   // a key, a cancel, the pad gone, the background, or another gate
        ended.protectedDataAvailable(request: Item265RequestDouble(), available: true) { offers += 1 }
        XCTAssertEqual(offers, 0, "an ended retry offers nothing")
    }

    // MARK: - (c) A laid-out pad (the end look: astra-8, astra-11, astra-19 and Gemini 4 Neon's mutation 3)

    /// The binding reads the pad makes, counted.
    private final class ReadCount { var reads = 0 }

    /// Home's log gate, which allows Face ID, laid out with the unlock on and its first read sealed (the protected data
    /// not available): no lockout, the binding's reads counted from here.
    private func sealedGate(_ count: ReadCount) async throws -> Screen {
        KeychainService.resetAttempts()
        let settings = AppSettings(alarm: true)
        settings.biometricUnlock = true
        BiometricBinding.protectedDataAvailableForTesting = false
        BiometricBinding.bindingReadForTesting = { count.reads += 1; return (errSecSuccess, Self.enrolled) }
        let screen = try layOut(PINEntryView(title: "Enter PIN to view log", allowBiometrics: true, onSuccess: {},
                                             onCancel: {}, onFailure: {}).environmentObject(settings))
        let up = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(up, "the pad is up")
        XCTAssertEqual(count.reads, 0, "sealed: no read while the data is not available")
        return screen
    }

    /// The phone's protected data becomes available, as iOS says so.
    private func dataBecomesAvailable() async {
        BiometricBinding.protectedDataAvailableForTesting = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// After a sealed read, the notice gives the pad's one retry: one binding read (a control; fails without the
    /// observer, astra-19 (a) and Gemini 4 Neon's mutation 3).
    func testTheNoticeAfterASealedReadRetriesOnce() async throws {
        let count = ReadCount()
        let screen = try await sealedGate(count)
        defer { screen.close() }
        await dataBecomesAvailable()
        XCTAssertEqual(count.reads, 1, "the one retry")
    }

    /// A digit typed first: the notice reads nothing (a guard; fails without the drop, astra-19 (b)).
    func testADigitTypedFirstLeavesTheNoticeNothingToDo() async throws {
        let count = ReadCount()
        let screen = try await sealedGate(count)
        defer { screen.close() }
        await press("PIN key 1", on: screen)
        await dataBecomesAvailable()
        XCTAssertEqual(count.reads, 0, "a key typed: no retry")
    }

    /// ⌫ pressed on the empty pad is a key too: the notice reads nothing (astra-8). Red: ⌫ changed no digit, nothing
    /// dropped the retry, and it read the binding.
    func testBackspaceOnTheEmptyPadDropsTheRetry() async throws {
        let count = ReadCount()
        let screen = try await sealedGate(count)
        defer { screen.close() }
        await press("PIN key ⌫", on: screen)
        await dataBecomesAvailable()
        XCTAssertEqual(count.reads, 0, "⌫ on an empty pad: no retry")
    }

    /// A lockout recorded since the pad appeared, before its once-a-second look at it: the retry reads it afresh, and
    /// with the pad locked reads no binding (astra-11). Red: the pad's earlier answer, no lockout, and a read.
    func testALockoutSinceThePadAppearedStopsTheRetry() async throws {
        let count = ReadCount()
        let screen = try await sealedGate(count)
        defer { screen.close(); KeychainService.resetAttempts() }
        for _ in 0..<5 { KeychainService.recordFailure() }   // the fifth locks the PIN
        XCTAssertGreaterThan(KeychainService.lockoutRemaining(), 0, "locked")
        await dataBecomesAvailable()
        XCTAssertEqual(count.reads, 0, "locked: no retry")
    }

    // MARK: - Laying out a screen (item 122's pattern)

    private static let screenSize = CGSize(width: 402, height: 874)

    /// Presses the key or button `label` names on the laid-out screen, once it is offered.
    private func press(_ label: String, on screen: Screen) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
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

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.screenSize)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
