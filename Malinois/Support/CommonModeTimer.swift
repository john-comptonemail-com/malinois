//
//  CommonModeTimer.swift
//  Malinois
//
//  One way to make a timer for the engine's security and safety transitions (item 73, review
//  2 R2.3): `Timer.scheduledTimer` runs in the run loop's `.default` mode only, which pauses
//  while the loop is tracking a touch — a scroll drag, a pressed control — so a dismiss, a
//  debounce, a sweep or a watchdog scheduled that way could miss its moment. The grace and
//  calibration countdowns learned this first ("stalls at N for ~10s"); every timer that
//  participates in a transition goes through here now.
//

import Foundation

extension Timer {
    /// A timer that keeps firing while the run loop is tracking a touch: scheduled on the main run loop in the `.common` modes. Its `work` is done
    /// in the step in which it runs out, so nothing can come between the two: once a timer is stopped or set anew, its earlier work never
    /// comes, and stopping it is the whole check (BACKLOG 290, the armed session's stage 6). Handed on to a task, as it was before, the work
    /// came a moment later, for something that could be over by then. It is on the main run loop always, so on the main thread (ADR 0023).
    @discardableResult
    static func commonMode(interval: TimeInterval, repeats: Bool, _ work: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
