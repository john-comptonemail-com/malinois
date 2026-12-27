//
//  PersistentNoise.swift
//  Malinois
//
//  A noise that goes on, for the Sound tripwire (BACKLOG 290; ADR 0127). Sound follows a room that slowly grows louder, so such a noise trips
//  nothing, and it makes Sound less sensitive while it lasts. This says when it is an event of its own. Pure: it is told each reading, and
//  answers.
//

import Foundation

struct PersistentNoise: Sendable {
    /// How far over the calibrated room the level that Sound follows has to be, in dB, at every sensitivity: the lowest whole number above
    /// every ordinary step that was found measured, a ventilation unit's 9.3 the largest.
    static let mark = 10.0
    /// Below this the room counts as itself again.
    static let nearTheRoom = 6.0
    /// For how much of the last minute it has to be over the mark; and for how long the room has to be itself, with no trip, until the noise is over.
    static let long = 30.0, window = 60.0
    /// While it lasts, an event this often, and only in a room that is not itself again; and one that comes back has the next no sooner than this
    /// after the last, or a fan that goes on and off would alert each time.
    static let again = 7_200.0, atLeast = 1_800.0
    /// No reading for longer than this is a pause: a clip with sound, the siren, a microphone that is down.
    private static let aPause = 1.0

    /// The readings of the last minute that were over the mark, and how long each stands for.
    private var over: [(at: TimeInterval, seconds: TimeInterval)] = []
    private var isOverFor = 0.0
    private var lastReading: TimeInterval?
    /// The room has been itself, with no trip, since then.
    private var quietSince: TimeInterval?
    /// It has had an event and is not over.
    private(set) var goesOn = false
    private var lastEvent: TimeInterval?

    /// A reading of the room at `now`, on the uptime clock: the level that Sound follows is `rise` dB over the calibrated room; `trips`: the reading itself is
    /// over the tripwire's bar. Answers whether an event is due, and does so at each reading until it is `heard`.
    mutating func isDue(rise: Double, trips: Bool, at now: TimeInterval) -> Bool {
        let since = lastReading.map { now - $0 } ?? 0
        lastReading = now
        if rise >= Self.mark, since <= Self.aPause {
            over.append((now, since))
            isOverFor += since
        }
        while let first = over.first, now - first.at >= Self.window {
            over.removeFirst()
            isOverFor -= first.seconds
        }
        if trips || rise > Self.nearTheRoom || since > Self.aPause { quietSince = nil } else if quietSince == nil { quietSince = now }
        if let quiet = quietSince, now - quiet >= Self.window { goesOn = false }
        guard let last = lastEvent else { return isLong }
        return goesOn ? now - last >= Self.again && rise > Self.nearTheRoom : isLong && now - last >= Self.atLeast
    }

    /// Half of the last minute; a hundredth of a second less, for what adding tenths leaves.
    private var isLong: Bool { isOverFor >= Self.long - 0.01 }

    /// It has its event. A quiet that has begun goes on.
    mutating func heard(at now: TimeInterval) {
        lastEvent = now
        goesOn = true
    }
}
