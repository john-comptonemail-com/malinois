//
//  ScreenRest.swift
//  Malinois
//
//  The Event Log and Settings, once the PIN has opened them, close by themselves after a minute without a touch (ADR 0149). Under Guided Access a disarmed
//  iPhone stays awake for ten minutes, and whoever picked it up in that time found them open.
//

import AVFoundation
import Combine
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// The minute, from when a screen behind the PIN opens until it closes. A sign of somebody only moves a time; the wait reads it when it ends, by a clock that
/// no setting moves.
@MainActor
final class ScreenRest: ObservableObject {
    /// Each finger that comes down in Malinois's window while Malinois is in front, whether or not a screen behind the PIN is open.
    let touches = PassthroughSubject<Void, Never>()
    /// While it isn't, Malinois's emblem covers the screen, and whoever touches that has seen nothing of what lies under it.
    var inFront = true
    /// No finger has come down on the open screen since it opened.
    private(set) var isUntouched = true
    /// The window that the listener stands on.
    fileprivate(set) weak var window: UIWindow?

    private var limit: TimeInterval = 60
    private var lastSign = ContinuousClock.now
    private var close: (() -> Void)?
    private var timer: Timer?
    /// The parts of the open screen that keep it open: a clip that plays, Share, a set-aside log's ZIP being made.
    private var holds: Set<UUID> = []

    /// A screen behind the PIN is open: `close` runs once `limit` has passed without a sign.
    func begin(limit: TimeInterval, close: @escaping () -> Void) {
        end()
        (self.limit, self.close, lastSign, isUntouched) = (limit, close, .now, true)
        wait(limit)
    }

    /// It has closed, whoever closed it.
    func end() {
        timer?.invalidate()
        (timer, close, holds) = (nil, nil, [])
    }

    /// A finger comes down in Malinois's window.
    fileprivate func aFingerCameDown() {
        somebodyIsThere()
        guard inFront else { return }
        isUntouched = false
        touches.send()
    }

    /// Somebody is there: a finger, a step of VoiceOver, a setting changed.
    func somebodyIsThere() { lastSign = .now }

    /// Whether the part `id` keeps the screen open. Once it no longer does, a whole minute begins.
    func hold(_ id: UUID, _ keepsOpen: Bool) {
        if keepsOpen { holds.insert(id) } else if holds.remove(id) != nil { somebodyIsThere() }
    }

    /// What iOS itself put over the open screen goes: a clip in full screen, a confirmation. SwiftUI takes only its own sheets along as the Event Log closes, and
    /// these stood over Home for whoever came by.
    func takeAwayWhatCoversTheScreen() { window?.rootViewController?.dismiss(animated: false) }

    private func wait(_ interval: TimeInterval) {
        timer = Timer.commonMode(interval: max(interval, 0.05), repeats: false) { [weak self] in self?.waitEnded() }
    }

    private func waitEnded() {
        guard let close else { return }
        guard holds.isEmpty else { return wait(limit) }
        let left = limit - (ContinuousClock.now - lastSign) / .seconds(1)
        guard left <= 0 else { return wait(left) }
        end()
        close()
    }
}

extension EnvironmentValues {
    /// Home's, for the screens that it opens; nil on a screen that a test lays out alone.
    @Entry var screenRest: ScreenRest?
}

extension View {
    /// Keeps the screen behind the PIN open while `keepsOpen` holds.
    func keepsTheScreenOpen(while keepsOpen: Bool) -> some View { modifier(KeepsTheScreenOpen(keepsOpen: keepsOpen)) }

    /// Runs `action` at each finger that comes down in Malinois's window.
    func onAnyTouch(perform action: @escaping () -> Void) -> some View { modifier(OnAnyTouch(action: action)) }
}

private struct KeepsTheScreenOpen: ViewModifier {
    let keepsOpen: Bool
    @State private var id = UUID()
    @Environment(\.screenRest) private var rest

    func body(content: Content) -> some View {
        content
            .onChange(of: keepsOpen, initial: true) { _, holds in rest?.hold(id, holds) }
            .onDisappear { rest?.hold(id, false) }
    }
}

/// A clip that runs keeps the Event Log open, in full screen too. There its event's screen has disappeared and has not gone, and takes no notice of anything until
/// it is back: so the clip tells the minute itself when it runs and when it is paused.
@MainActor
final class ClipHold: ObservableObject {
    private let id = UUID()
    private var status: AnyCancellable?

    func follow(_ player: AVPlayer, for rest: ScreenRest?) {
        status = player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak rest, id] status in
            MainActor.assumeIsolated { rest?.hold(id, status != .paused) }
        }
    }

    /// The clip's place on the screen has disappeared: left, and nothing holds any more, or only covered. Then something is presented over the window.
    func itsPlaceDisappeared(for rest: ScreenRest?) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard !windows.contains(where: { $0.rootViewController?.presentedViewController != nil }) else { return }
        status = nil
        rest?.hold(id, false)
    }
}

private struct OnAnyTouch: ViewModifier {
    let action: () -> Void
    @Environment(\.screenRest) private var rest

    func body(content: Content) -> some View {
        content.onReceive(rest?.touches.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { _ in action() }
    }
}

/// Puts the listener on the window that Home stands in, where sheets and the screens pushed over Home stand too. Nothing is drawn.
struct EveryTouch: UIViewRepresentable {
    let rest: ScreenRest

    func makeUIView(context: Context) -> UIView { Place(rest) }
    func updateUIView(_ uiView: UIView, context: Context) {}
    static func dismantleUIView(_ uiView: UIView, coordinator: ()) { (uiView as? Place)?.takeOff() }

    private final class Place: UIView {
        private let rest: ScreenRest
        private let recognizer: EveryTouchRecognizer

        init(_ rest: ScreenRest) {
            self.rest = rest
            recognizer = EveryTouchRecognizer(rest)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        /// What covers the whole screen, as a clip in full screen or a PIN pad does, takes Home out of the window for as long as it is up. The listener stays, since a
        /// finger there counts too.
        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard let newWindow, newWindow !== recognizer.view else { return }
            takeOff()
            newWindow.addGestureRecognizer(recognizer)
            rest.window = newWindow
        }

        func takeOff() { recognizer.view?.removeGestureRecognizer(recognizer) }
    }
}

/// Hears every finger and takes none: it never recognizes anything, so it neither keeps a touch from what lies under it nor waits for another gesture.
final class EveryTouchRecognizer: UIGestureRecognizer {
    private weak var rest: ScreenRest?

    init(_ rest: ScreenRest) {
        self.rest = rest
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        rest?.aFingerCameDown()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { rest?.somebodyIsThere() }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lifted(event) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lifted(event) }

    /// Fails once no finger is left, so that iOS begins anew with the next one.
    private func lifted(_ event: UIEvent) {
        rest?.somebodyIsThere()
        let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
        if !down { state = .failed }
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
