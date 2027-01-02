//
//  Item290EveryOrder.swift
//  MalinoisTests
//
//  Goes through every order of the things that can happen, up to a set length, on the app's own code, and asks after each one whether what
//  must always hold still does. The other tests hold the orders that somebody thought of. The first order that breaks something is told in
//  plain words, and none that is shorter breaks it. An order that cannot happen on a phone is left out: what can follow what is each phone's
//  to say (`canHappen`). This is testing up to a length and no proof.
//
//  In every run of the suite the orders are as long as a few seconds allow. With MALINOIS_EVERY_ORDER=night they are longer: from the command
//  line TEST_RUNNER_MALINOIS_EVERY_ORDER=night before the test command.
//

import XCTest
@testable import Malinois

/// A small phone around one of the files that decide: what can happen to it, what it does then as the engine does it, and what must hold after.
@MainActor
protocol EveryOrderPhone {
    /// What can happen. Its raw value is what the order says when it is told.
    associatedtype Thing: CaseIterable, Hashable, RawRepresentable where Thing.RawValue == String
    /// All that what comes later can depend on, with the times counted from now: two orders that lead to the same go on alike.
    associatedtype Remembered: Hashable

    /// Where the order begins, in words.
    var start: String { get }
    var remembered: Remembered { get }

    func canHappen(_ thing: Thing) -> Bool

    /// It happens. Answers what that breaks, each in words that begin with the rule or the promise; mostly nothing.
    mutating func happens(_ thing: Thing) -> [String]

    /// What can be asked of a situation by itself, whatever led to it, and is too much to ask after each step.
    func lookedAt() -> [String]
}

extension EveryOrderPhone {
    func lookedAt() -> [String] { [] }
}

/// The lengths: one for every run of the suite, one for a night.
enum EveryOrderLength {
    private static let asked = ProcessInfo.processInfo.environment["MALINOIS_EVERY_ORDER"]
    static let isNight = asked == "night"
    /// A word that asks for no length: the orders would be the suite's, and a night with a slip of the pen in it would look like one.
    static let notUnderstood = asked.flatMap { ["", "night"].contains($0) ? nil : "MALINOIS_EVERY_ORDER asks for a length that there is not: \($0)" }
    static func of(_ suite: Int, night: Int) -> Int { isNight ? night : suite }
}

/// A walk through the orders, and what it found.
@MainActor
struct EveryOrder<Phone: EveryOrderPhone> {
    /// The shortest order that breaks one thing, the first of them, and how many do.
    struct Broken {
        var start: String
        var order: [Phone.Thing]
        var times = 1

        var words: String { "from \(start): " + order.map(\.rawValue).joined(separator: "; ") }
    }

    let name: String
    private(set) var steps = 0
    private(set) var broken: [String: Broken] = [:]
    private var began = ContinuousClock.now

    init(_ name: String) { self.name = name }

    // MARK: - Every order up to a length

    mutating func walk(from starts: [Phone], length: Int, things: [Phone.Thing] = Array(Phone.Thing.allCases)) {
        began = .now
        let before = steps
        var order: [Phone.Thing] = []
        order.reserveCapacity(length)
        for start in starts { go(on: start, length, things, &order) }
        say("every order of up to \(length) of \(things.count) things, \(steps - before) steps")
    }

    private mutating func go(on phone: Phone, _ left: Int, _ things: [Phone.Thing], _ order: inout [Phone.Thing]) {
        for thing in things where phone.canHappen(thing) {
            steps += 1
            var next = phone
            order.append(thing)
            let breaks = next.happens(thing)
            if !breaks.isEmpty { note(breaks, phone.start, order) }
            if left > 1 { go(on: next, left - 1, things, &order) }
            order.removeLast()
        }
    }

    // MARK: - Each situation once

    /// Goes on from each situation once, the nearest first, until there is no new one: so it covers orders of any length, where the
    /// situations are few. If something that matters were missing from what is remembered, orders would be left out without a word. So it
    /// stands beside the full orders and not in their place, and `leavesSomethingOut` asks for that.
    mutating func visitEachSituation(from starts: [Phone], things: [Phone.Thing] = Array(Phone.Thing.allCases), atMost: Int = 300_000) {
        began = .now
        let before = steps
        var seen: Set<Phone.Remembered> = []
        var found: [(phone: Phone, from: Int, by: Phone.Thing?, away: Int)] = []
        for start in starts where seen.insert(start.remembered).inserted { found.append((start, -1, nil, 0)) }
        func order(to place: Int, and last: Phone.Thing?) -> [Phone.Thing] {
            var its: [Phone.Thing] = last.map { [$0] } ?? [], at = place
            while at >= 0, let by = found[at].by { its.append(by); at = found[at].from }
            return its.reversed()
        }
        var next = 0, farthest = 0
        while next < found.count, found.count < atMost {
            let (phone, _, _, away) = found[next]
            farthest = max(farthest, away)
            let here = phone.lookedAt()
            if !here.isEmpty { note(here, phone.start, order(to: next, and: nil)) }
            for thing in things where phone.canHappen(thing) {
                steps += 1
                var after = phone
                let breaks = after.happens(thing)
                if !breaks.isEmpty { note(breaks, phone.start, order(to: next, and: thing)) }
                if seen.insert(after.remembered).inserted { found.append((after, next, thing, away + 1)) }
            }
            next += 1
        }
        if next < found.count { note(["The situations do not come to an end, so what is remembered holds something that only grows"], "", []) }
        say("each situation once: \(found.count) situations, \(steps - before) steps, the farthest \(farthest) things away")
    }

    /// One thing in one situation.
    private struct Step: Hashable {
        let from: Phone.Remembered
        let thing: Phone.Thing
    }

    /// Whether what is remembered leaves something out: two orders that lead to the same go on differently. Answers the first case in words.
    static func leavesSomethingOut(from starts: [Phone], length: Int, things: [Phone.Thing] = Array(Phone.Thing.allCases)) -> String? {
        var led: [Step: (to: Phone.Remembered, breaks: [String], order: [Phone.Thing])] = [:], answer: String?
        func words(_ order: [Phone.Thing]) -> String { order.map(\.rawValue).joined(separator: "; ") }
        func go(on phone: Phone, _ left: Int, _ order: [Phone.Thing]) {
            let from = phone.remembered
            for thing in things where answer == nil && phone.canHappen(thing) {
                var next = phone
                let breaks = next.happens(thing), to = next.remembered, its = order + [thing], step = Step(from: from, thing: thing)
                if let other = led[step] {
                    if other.to != to || other.breaks != breaks {
                        answer = "\(words(its)) - and - \(words(other.order)) - lead on differently:\n\(to) \(breaks)\n\(other.to) \(other.breaks)"
                    }
                } else { led[step] = (to, breaks, its) }
                if left > 1 { go(on: next, left - 1, its) }
            }
        }
        for start in starts { go(on: start, length, []) }
        return answer
    }

    // MARK: - What was found

    private mutating func note(_ breaks: [String], _ start: String, _ order: [Phone.Thing]) {
        for what in breaks {
            guard let old = broken[what] else { broken[what] = Broken(start: start, order: order); continue }
            broken[what]?.times += 1
            if order.count < old.order.count { broken[what] = Broken(start: start, order: order, times: old.times + 1) }
        }
    }

    private func say(_ what: String) {
        let seconds = (ContinuousClock.now - began) / .seconds(1)
        print("EVERY ORDER, \(name): \(what), \(String(format: "%.2f", seconds)) s")
    }

    /// Fails for each thing that an order breaks and that is not `known`, and for each `known` one that no order runs into any more: its line
    /// goes. `atLeast`: how many steps there must have been, so that a walk that has become short does not pass.
    func holds(known: [String] = [], atLeast: Int, file: StaticString = #filePath, line: UInt = #line) {
        if let what = EveryOrderLength.notUnderstood { XCTFail(what, file: file, line: line) }
        for (what, it) in broken.sorted(by: { ($0.value.order.count, $0.key) < ($1.value.order.count, $1.key) }) where !known.contains(what) {
            XCTFail("\(what). \(it.times == 1 ? "One order breaks" : "\(it.times) orders break") it. The shortest, \(it.words)", file: file, line: line)
        }
        for what in known where broken[what] == nil {
            XCTFail("It holds now, so its line goes from the list of what is known not to hold: \(what)", file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(steps, atLeast, "\(name): the walk is shorter than it was", file: file, line: line)
    }
}
