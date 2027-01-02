//
//  Item290PicturesOrderTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 13 after the looks at its cures: every order of up to five things that can happen to the pictures that Vision gets, on the value that keeps
//  their time (`VisionWatch`), against an account of its own. No camera and no engine: that each place in the engine tells the value is in `Item290VisionPicturesTests`.
//
//  What must hold after each of them:
//  1. A camera that is warm and wanted, and that no photo or clip has, is never without a moment from which its next picture is expected.
//  2. One silence has one beginning. Thirty seconds of it on the screen, but for Malinois's own photos and clips, are told by the next thing that happens there, whatever
//     came in between, and nothing shorter is.
//  3. iOS or the charger is named only where pictures still came until then.
//  4. An outage is told once, and ends only when Vision compares a picture that is newer than what took the camera last.
//  5. While a photo or clip has the camera and its time isn't over, no picture is waited for but one that iOS or the charger keeps away.
//  6. Where Vision needs no camera, none is waited for.
//

import XCTest
@testable import Malinois

final class Item290PicturesOrderTests: XCTestCase {

    private enum Thing: String, CaseIterable {
        case aPicture = "a picture"
        case aPictureLeftOut = "a picture that Vision leaves out"
        case aLatePicture = "a picture from a second ago"
        case threeSeconds = "three seconds"
        case sixSeconds = "six seconds"
        case thirtyOneSeconds = "thirty-one seconds"
        case aLook = "a look"
        case theCameraIsAskedFor = "the camera is asked for"
        case theCameraRuns = "it runs"
        case iOSTakesIt = "iOS takes it"
        case theCableOutOrIn = "the cable slips out, or is in again"
        case aPhotoBeginsOrEnds = "a photo begins, or ends"
        case thePhotosTimeIsOver = "the photo's time is over"
        case offOrOn = "Malinois leaves the screen, or is back"
    }

    /// What the engine tells as a photo on battery ends.
    private static let aPhotoEndsOnBattery: [VisionWatch.Happening] = [.captureLetsTheCameraGo(isNeeded: false)]

    /// What is true, by the sentences above. It never asks the value.
    private struct Truth {
        var now: TimeInterval = 100
        /// On the charger, and whether Vision was to watch or has compared a picture: then a change to battery is an outage.
        var isWarm: Bool, isToWatch: Bool
        var onScreen = true, hasAPhoto = false, isItsTimeOver = false
        /// For how long no picture has come on the screen, nil while none is expected; since when; and whether iOS or the charger took the camera then.
        var silent: Double?, since: TimeInterval = 100, isFromOutside = false
        /// A picture from before it says nothing: the last return, or what took the camera last.
        var noneBefore = -TimeInterval.infinity
        var isTold = false, told = 0

        /// A photo or clip whose time is over still has the camera, and that is why none comes.
        private var isKept: Bool { hasAPhoto && isItsTimeOver && !isFromOutside && silent != nil && !isTold }

        func accepts(_ time: TimeInterval) -> Bool { onScreen && time >= noneBefore && (silent == nil && !isTold || time >= since) }

        mutating func passes(_ seconds: Double) {
            now += seconds
            if onScreen, !isTold { silent? += seconds }
        }

        /// Whether what happens now, or a picture of `time`, finds thirty seconds over.
        mutating func finds(at time: TimeInterval) -> Bool {
            guard onScreen, !isTold, let silent, silent - (now - time) >= 30 else { return false }
            isTold = true
            told += 1
            return told <= OutageTracker.maxOutages
        }

        mutating func sees(_ thing: Thing) {
            switch thing {
            case .aPicture, .aLatePicture: gets(aPictureOf: thing == .aPicture ? now : now - 1, isCompared: true)
            case .aPictureLeftOut: gets(aPictureOf: now, isCompared: false)
            case .theCameraIsAskedFor, .theCameraRuns: expects()
            case .iOSTakesIt where onScreen: isTaken()
            case .theCableOutOrIn:
                isWarm.toggle()
                if hasAPhoto { if isWarm, isItsTimeOver { expects() } } else if isWarm { expects() } else { standsDown() }
            case .thePhotosTimeIsOver:
                isItsTimeOver = true
                if isWarm { expects() }
            case .aPhotoBeginsOrEnds where !hasAPhoto:
                hasAPhoto = true
                if !isFromOutside { silent = nil }
            case .aPhotoBeginsOrEnds:
                if isKept, !isWarm { silent = nil }
                (hasAPhoto, isItsTimeOver) = (false, false)
                if isWarm { expects() } else { standsDown() }
            case .offOrOn:
                onScreen.toggle()
                if onScreen { noneBefore = now }
            default: break
            }
        }

        private mutating func expects() {
            if silent == nil, !isTold { (silent, since) = (0, now) }
        }

        private mutating func gets(aPictureOf time: TimeInterval, isCompared: Bool) {
            guard accepts(time) else { return }
            if isCompared { isToWatch = true }
            guard isTold ? isCompared : silent != nil && !isKept else { return }
            (silent, since, isTold, isFromOutside) = (hasAPhoto ? nil : now - time, time, false, false)
        }

        private mutating func isTaken() {
            noneBefore = now
            guard !isTold, !isFromOutside, !isKept else { return }
            isFromOutside = (silent ?? 0) <= 5
            expects()
        }

        private mutating func standsDown() {
            if isToWatch { isTaken() } else if !isTold { (silent, isFromOutside) = (nil, false) }
        }
    }

    func testEveryOrderOfWhatCanHappenToThePictures() {
        var orders = 0, outages = 0, blamed = Set<String>(), broken: [String] = []
        func go(_ watch: VisionWatch, _ truth: Truth, _ order: [Thing], upTo length: Int) {
            for thing in Thing.allCases {
                var watch = watch, truth = truth
                guard let problems = happens(thing, &watch, &truth) else { continue }
                orders += 1
                let all = problems + holds(watch, truth)
                if !all.isEmpty, broken.count < 5 { broken.append("\((order + [thing]).map(\.rawValue).joined(separator: "; ")): \(all)") }
                outages += watch.outages.isOpen ? 1 : 0
                if case .out(let wait) = watch.state { blamed.insert("\(wait.cause)") }
                if order.count + 1 < length { go(watch, truth, order + [thing], upTo: length) }
            }
        }
        var watch = VisionWatch()
        XCTAssertEqual(watch.happens(.cameraIsAskedFor, at: 99), [])
        XCTAssertEqual(watch.happens(.cameraRuns, at: 99.5), [])
        XCTAssertEqual(watch.happens(.picture, at: 100), [.shortStop(.noPictures, 1, isAddedUp: false)], "a start's own second is not added up")
        XCTAssertEqual(watch.happens(.comparison, at: 100), [])
        go(watch, Truth(isWarm: true, isToWatch: true, silent: 0), [], upTo: 5)
        XCTAssertEqual(broken, [], "armed on the charger")
        broken = []
        go(VisionWatch(), Truth(isWarm: false, isToWatch: false), [], upTo: 5)
        XCTAssertEqual(broken, [], "armed on battery")
        XCTAssertGreaterThan(orders, 300_000, "every order of up to five things")
        XCTAssertGreaterThan(outages, 10_000, "a control")
        XCTAssertEqual(blamed.count, VisionWatch.Cause.allCases.count, "each cause came up - a control: \(blamed.sorted())")
    }

    /// One more thing, told to both; whether the value tells an outage where one is true, or nil where the thing can't happen then.
    private func happens(_ thing: Thing, _ watch: inout VisionWatch, _ truth: inout Truth) -> [String]? {
        if let seconds = [Thing.threeSeconds: 3.0, .sixSeconds: 6, .thirtyOneSeconds: 31][thing] {
            truth.passes(seconds)
            return []
        }
        guard let happening = Self.told(of: thing, truth) else { return nil }
        let time = thing == .aLatePicture ? truth.now - 1 : truth.now, isAPicture = [.aPicture, .aPictureLeftOut, .aLatePicture].contains(thing)
        let said = happening.flatMap { watch.happens($0, at: time) }
        let isAsked = isAPicture ? truth.accepts(time) : thing == .offOrOn ? !truth.onScreen : !happening.isEmpty
        if thing == .offOrOn { truth.sees(thing) }   // back on the screen first
        let tells = isAsked && truth.finds(at: time)
        if thing != .offOrOn { truth.sees(thing) }
        let openings = said.count { if case .unavailable = $0 { true } else { false } }
        return openings == (tells ? 1 : 0) ? [] : ["told \(openings) times, not \(tells ? 1 : 0)"]
    }

    /// What the engine would tell the value; nil where the thing can't happen.
    private static func told(of thing: Thing, _ truth: Truth) -> [VisionWatch.Happening]? {
        let givesPictures = truth.isWarm && truth.onScreen, isFree = truth.isWarm && !truth.hasAPhoto
        let standsDown = truth.isToWatch ? VisionWatch.Happening.changeToBattery : .needsNoCamera
        return switch thing {
        case .threeSeconds, .sixSeconds, .thirtyOneSeconds: nil
        case .aPicture, .aLatePicture: givesPictures ? [.picture, .comparison] : nil
        case .aPictureLeftOut: givesPictures ? [.picture] : nil
        case .aLook: truth.onScreen ? [.look] : nil
        case .theCameraIsAskedFor: isFree ? [.cameraIsAskedFor] : nil
        case .theCameraRuns: isFree ? [.cameraRuns] : nil
        case .iOSTakesIt: truth.isWarm || truth.hasAPhoto && truth.isToWatch ? [.iOSTakesTheCamera] : nil
        case .theCableOutOrIn where truth.hasAPhoto: !truth.isWarm && truth.isItsTimeOver ? [.captureKeepsTheCamera] : []   // its end decides
        case .theCableOutOrIn: [truth.isWarm ? standsDown : .cameraIsAskedFor]
        case .aPhotoBeginsOrEnds where !truth.hasAPhoto: truth.onScreen ? [.captureTakesTheCamera] : nil
        case .aPhotoBeginsOrEnds: truth.isWarm ? [.captureLetsTheCameraGo(isNeeded: true)] : aPhotoEndsOnBattery + [standsDown]
        case .thePhotosTimeIsOver: truth.hasAPhoto ? (truth.isWarm ? [.captureKeepsTheCamera] : []) : nil
        case .offOrOn: [truth.onScreen ? .malinoisLeaves : .malinoisIsBack]
        }
    }

    private func holds(_ watch: VisionWatch, _ truth: Truth) -> [String] {
        switch watch.state {
        case .paused: return truth.isTold || truth.silent != nil ? ["no picture is expected, and \(truth.silent ?? 30) seconds are true, told: \(truth.isTold)"] : []
        case .out: return truth.isTold ? [] : ["out, and that is not so"]
        case .expected(let wait):
            guard !truth.isTold, let silent = truth.silent else { return ["a picture is expected, and none is, told: \(truth.isTold)"] }
            var problems: [String] = []
            if truth.onScreen, let left = watch.timeLeft(at: truth.now), abs(left - max(0, 30 - silent)) > 0.001 { problems.append("\(left) seconds left, after \(silent)") }
            if [.interrupted, .stoodDown].contains(wait.cause) != truth.isFromOutside { problems.append("\(wait.cause), from outside: \(truth.isFromOutside)") }
            return problems
        }
    }

    /// Short stops are added up where pictures stopped by themselves for more than five seconds, or iOS or the charger took them, whatever Malinois then did with the camera.
    /// Told once, from the second on, with thirty seconds in all. Not Malinois's own starts and photos, one that a photo cuts short, or one with time off the screen in it.
    func testWhichShortStopsAreAddedUp() {
        let stops: [(String, [VisionWatch.Happening], Double, Bool)] = [
            ("by themselves", [], 20, true), ("not longer than Vision still compares", [], 5, false),
            ("iOS", [.iOSTakesTheCamera], 20, true), ("iOS, and the camera starts again", [.iOSTakesTheCamera, .cameraIsAskedFor, .cameraRuns], 20, true),
            ("the charger", [.changeToBattery, .cameraIsAskedFor, .cameraRuns], 20, true),
            ("a slow start", [.cameraIsAskedFor, .cameraRuns], 20, false),
            ("a start with a picture of the last one in it", [.cameraIsAskedFor, .picture, .cameraRuns], 20, false),
            ("after a photo", [.captureTakesTheCamera, .captureLetsTheCameraGo(isNeeded: true), .cameraIsAskedFor, .cameraRuns], 20, false),
        ]
        for (what, first, seconds, isAddedUp) in stops {
            var watch = VisionWatch(), now = 100.0, told = 0
            _ = watch.happens(.cameraRuns, at: now)
            _ = watch.happens(.picture, at: now)
            for number in 1...3 {
                for happening in first { _ = watch.happens(happening, at: now) }
                now += seconds
                let said = watch.happens(.picture, at: now) + watch.happens(.comparison, at: now)
                told += said.count { $0 == .unavailableMoreThanOnce }
                XCTAssertEqual(told, isAddedUp && number > 1 ? 1 : 0, "\(what), \(number)")
            }
        }
        for (what, cut) in [("a photo", [VisionWatch.Happening.captureTakesTheCamera, .captureLetsTheCameraGo(isNeeded: true)]), ("time off the screen", [.malinoisLeaves, .malinoisIsBack])] {
            var watch = VisionWatch(), now = 100.0
            _ = watch.happens(.cameraRuns, at: now)
            _ = watch.happens(.picture, at: now)
            for _ in 1...3 {
                now += 20
                for happening in cut {
                    XCTAssertFalse(watch.happens(happening, at: now).contains(.unavailableMoreThanOnce), what)
                    now += 1
                }
                XCTAssertFalse(watch.happens(.picture, at: now).contains(.unavailableMoreThanOnce), what)
            }
        }
    }

    /// Each time without pictures that is dropped goes to the iPhone's own system log, whatever cut it short. What iOS does in a silence that was there before cuts nothing
    /// short, and a photo on battery begins no wait that could have an end (red: 0.0 seconds, at each).
    func testADroppedTimeIsInTheSystemLog() {
        for (what, happening) in [("a photo", VisionWatch.Happening.captureTakesTheCamera), ("Vision needs no camera", .needsNoCamera)] {
            var watch = VisionWatch()
            _ = watch.happens(.cameraRuns, at: 100)
            _ = watch.happens(.picture, at: 100)
            XCTAssertEqual(watch.happens(happening, at: 112), [.shortStop(.noPictures, 12, isAddedUp: false)], what)
        }
        var watch = VisionWatch()
        _ = watch.happens(.cameraRuns, at: 100)
        _ = watch.happens(.picture, at: 100)
        XCTAssertEqual(watch.happens(.iOSTakesTheCamera, at: 112), [], "iOS")
        XCTAssertEqual(watch.happens(.picture, at: 115), [.shortStop(.noPictures, 15, isAddedUp: true)], "one silence")
        var onBattery = VisionWatch()
        let said = ([.captureTakesTheCamera] + Self.aPhotoEndsOnBattery + [.needsNoCamera]).flatMap { onBattery.happens($0, at: 100) }
        XCTAssertEqual(said, [], "a photo on battery")
        XCTAssertEqual(onBattery.state, .paused)
    }

    /// No picture for sixteen seconds, and then Malinois asks for the camera, as for another lens: the sixteen seconds were not its doing, and two such times are added up.
    /// A start that is slow by itself, right after a picture, is none. And a silence that becomes an outage is told as that alone. Red: the request took them out of the sum.
    func testARequestInALongSilenceDoesNotTakeItOutOfTheSum() {
        let anOutage = VisionWatch.Said.unavailable(.noPictures)
        for (before, start, expected) in [(16.0, 1.0, [VisionWatch.Said.unavailableMoreThanOnce]), (4, 25, []), (16, 15, [anOutage, anOutage])] {
            var watch = VisionWatch(), now = 100.0, told: [VisionWatch.Said] = []
            _ = watch.happens(.cameraRuns, at: now)
            _ = watch.happens(.picture, at: now)
            for _ in 1...2 {
                now += before
                told += watch.happens(.cameraIsAskedFor, at: now) + watch.happens(.cameraRuns, at: now)
                now += start
                told += watch.happens(.picture, at: now) + watch.happens(.comparison, at: now)
            }
            told.removeAll { if case .shortStop = $0 { true } else if case .watchesAgain = $0 { true } else { false } }
            XCTAssertEqual(told, expected, "\(before) seconds, and \(start) for the start")
        }
    }

    /// A start that never answers, though pictures come: once Vision compares one the camera works, and an event has Vision's readings. A picture alone can be the last
    /// start's.
    func testAPictureThatVisionComparesSettlesTheRequest() {
        for compares in [false, true] {
            var watch = VisionWatch()
            _ = watch.happens(.cameraIsAskedFor, at: 100)
            _ = watch.happens(.picture, at: 101)
            if compares { _ = watch.happens(.comparison, at: 101) }
            XCTAssertEqual(watch.isOut(at: 102), !compares, "compared: \(compares)")
            XCTAssertEqual(watch.happens(.look, at: 131), [.unavailable(compares ? .noPictures : .notStarted)], "compared: \(compares)")
        }
    }

    /// A picture is still on its way as iOS takes the camera, or the charger goes: the cause stays. So it is where that happens a second time, before the outage is told or
    /// after it (red: that picture ended either). One taken after it ends them.
    func testAPictureOnItsWayDoesNotHideWhatTookTheCamera() {
        for (happening, cause) in [(VisionWatch.Happening.iOSTakesTheCamera, VisionWatch.Cause.interrupted), (.changeToBattery, .stoodDown)] {
            var watch = VisionWatch()
            _ = watch.happens(.cameraRuns, at: 100)
            _ = watch.happens(.picture, at: 100)
            _ = watch.happens(happening, at: 101)
            let wait = watch.wait
            XCTAssertEqual(watch.happens(.picture, at: 100.5) + watch.happens(.comparison, at: 100.5), [], "\(cause)")
            XCTAssertEqual(watch.wait, wait, "\(cause)")
            _ = watch.happens(happening, at: 113)   // it was free for a moment, and is taken again
            XCTAssertEqual(watch.happens(.picture, at: 112.9) + watch.happens(.comparison, at: 112.9), [], "\(cause), once more")
            XCTAssertEqual(watch.wait, wait, "\(cause), once more")
            XCTAssertEqual(watch.happens(.look, at: 131), [.unavailable(cause)])
            _ = watch.happens(happening, at: 141)
            XCTAssertEqual(watch.happens(.picture, at: 140.9) + watch.happens(.comparison, at: 140.9), [], "\(cause), and after it was told")
            XCTAssertEqual(watch.happens(.comparison, at: 150), [.watchesAgain(after: 50)], "\(cause)")
        }
    }

    /// The timer ends the wait that it was set for, and no later one, nor anything off the screen. What is left of a wait stands still there.
    func testTheTimerEndsItsOwnWaitAlone() throws {
        var watch = VisionWatch()
        _ = watch.happens(.cameraIsAskedFor, at: 100)
        let asked = try XCTUnwrap(watch.wait)
        XCTAssertEqual(watch.timeLeft(at: 110), 20)
        _ = watch.happens(.picture, at: 101)
        XCTAssertEqual(watch.timeIsUp(of: asked), [], "a picture of the last start came, and the request stands")
        XCTAssertEqual(watch.timeLeft(at: 110), 21, "with a time of its own")
        _ = watch.happens(.cameraRuns, at: 102)
        XCTAssertEqual(watch.timeLeft(at: 110), 21, "the camera runs")
        _ = watch.happens(.picture, at: 110)
        let picture = try XCTUnwrap(watch.wait)
        _ = watch.happens(.malinoisLeaves, at: 115)
        XCTAssertNil(watch.timeLeft(at: 120), "off the screen")
        XCTAssertEqual(watch.timeIsUp(of: picture), [], "off the screen")
        _ = watch.happens(.malinoisIsBack, at: 700)
        XCTAssertEqual(watch.timeLeft(at: 700), 25, "what was left of it")
        XCTAssertEqual(watch.timeIsUp(of: picture), [.unavailable(.noPictures)])
        XCTAssertNil(watch.timeLeft(at: 700))
        XCTAssertEqual(watch.timeIsUp(of: picture), [], "once")
    }
}
