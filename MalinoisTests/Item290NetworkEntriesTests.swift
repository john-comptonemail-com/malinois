//
//  Item290NetworkEntriesTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the response page's change 6 (docs/design/1.17/response-table.md, row 6 and Appendix E; ADR 0126): a network that is gone for
//  30 seconds with no alarm has a quiet entry, and one when it is back, with how long. Three such losses in an armed session, the third with
//  no return. They have a count and a clock of their own: written with the switch off, during a photo or clip and under the "Calibrated" card.
//  The 30 seconds are short here, or a clock of the test's own is set forward.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290NetworkEntriesTests: XCTestCase {
    private static let gone = "networkLost", last = "networkLossesCapped"
    private static func back(_ seconds: Int) -> String { "networkBack.\(seconds)" }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Network")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// A clock that stands still until the test sets it forward.
    @MainActor private final class Clock {
        private(set) var now = ContinuousClock.now
        func forward(_ seconds: Double) { now += .seconds(seconds) }
    }

    /// Armed in Stealth on Pro with a network, "Alarm on suspected attack" off, a front photo for each trip, unless `configure` says otherwise.
    /// `seconds`: what stands for the 30.
    private func phone(_ seconds: TimeInterval, _ clock: Clock? = nil, _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = seconds
        timing.alertDuration = 30
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        if let clock { phone.engine.lapseClockForTesting = { clock.now } }
        return phone
    }

    private func armed(_ seconds: TimeInterval, _ clock: Clock? = nil, _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        let phone = phone(seconds, clock, configure)
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func pump(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 4), what, file: file, line: line)
    }

    /// The network's entries, oldest first, those of the losses that sounded the alarm among them as "Signal loss".
    private func entries(_ phone: Item290ArmedPhone) -> [String] {
        phone.store.events.reversed().compactMap { event in
            if event.isSignalLoss { return "Signal loss" }
            return event.stateChange.flatMap { $0.hasPrefix("network") ? $0 : nil }
        }
    }

    private func lose(_ phone: Item290ArmedPhone) { phone.engine.simulateConnectivityForTesting(online: false) }
    private func find(_ phone: Item290ArmedPhone) { phone.engine.simulateConnectivityForTesting(online: true) }

    // MARK: - Gone and back

    /// Gone for long enough, and back: two quiet entries of this armed session, with no alert, photo or warning. Red: the log said nothing.
    func testALossAndItsReturn() throws {
        let phone = armed(0.2)
        var alerts = 0
        phone.engine.cloudCoordinator.factPushedForTesting = { if !$0.isStateChange { alerts += 1 } }
        lose(phone)
        wait("its entry") { entries(phone) == [Self.gone] }
        find(phone)
        XCTAssertEqual(entries(phone), [Self.gone, Self.back(1)])
        let session = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" }?.armedSession)
        XCTAssertTrue(phone.store.events.filter { $0.stateChange?.hasPrefix("network") ?? false }.allSatisfy { $0.armedSession == session }, "of this session")
        XCTAssertEqual(alerts, 0)
        XCTAssertEqual(phone.camera.stills.count, 0)
        XCTAssertFalse(phone.engine.alertActive)
        phone.engine.disarm()
    }

    /// A shorter one leaves nothing, and neither does its return. Nor does a network that was gone before the phone was armed: none was seen. A guard.
    func testWhatLeavesNothing() {
        let short = armed(30)
        lose(short)
        pump(0.3)
        find(short)
        XCTAssertEqual(entries(short), [], "a moment")
        short.engine.disarm()
        XCTAssertEqual(entries(short), [])

        let clock = Clock(), almost = armed(30, clock)
        lose(almost)
        clock.forward(29)
        find(almost)
        XCTAssertEqual(entries(almost), [], "29 seconds, and back")
        lose(almost)
        clock.forward(29)
        almost.engine.disarm()
        XCTAssertEqual(entries(almost), [], "29 seconds, and the PIN")

        let before = phone(0.2)
        lose(before)
        Item290ArmedRig.arm(before)
        pump(0.6)
        find(before)
        XCTAssertEqual(entries(before), [], "gone before the phone was armed")
        before.engine.disarm()
    }

    /// The first two have their return, the third says that it has none, and later ones have nothing: five at most. The next armed session counts afresh.
    func testTheThirdHasNoReturnAndLaterOnesNothing() {
        let clock = Clock(), phone = armed(30, clock)
        for length in [40.0, 250, 60, 70] {
            lose(phone)
            clock.forward(length)
            find(phone)
        }
        XCTAssertEqual(entries(phone), [Self.gone, Self.back(40), Self.gone, Self.back(250), Self.last])
        phone.engine.disarm()
        Item290ArmedRig.arm(phone)
        lose(phone)
        clock.forward(31)
        find(phone)
        XCTAssertEqual(entries(phone).suffix(2), [Self.gone, Self.back(31)], "the next armed session's first")
        phone.engine.disarm()
    }

    // MARK: - Whatever the phone is doing

    /// Its clock runs while a photo is being taken, under the "Calibrated" card, and with the switch on for a phone that has just been moved, which has no
    /// alarm. Red: nothing, as with any loss.
    func testItIsWrittenWhateverThePhoneIsDoing() {
        let answering = armed(0.2)
        answering.camera.holdStills = true
        answering.engine.handleTrip(.touch)
        wait("a photo is being taken - a control") { answering.camera.stills.count == 1 }
        lose(answering)
        wait("during a photo") { entries(answering) == [Self.gone] }
        XCTAssertEqual(answering.engine.sessionPhase, .responding, "still being taken - a control")
        answering.camera.releaseStills()
        answering.engine.disarm()

        let card = Item290ArmedRig.phone(timing: { var t = EngineCharacterizationTests.fastTiming; t.blackoutDebounce = 0.2; t.calibrationReview = 5; return t }())
        card.engine.beginArming()
        card.engine.confirmGuidedAccessAndStartGrace()
        wait("the card - a control") { card.engine.sessionPhase == .card }
        let earlier = entries(card).count
        lose(card)
        wait("under the card") { entries(card).count == earlier + 1 }
        XCTAssertEqual(card.engine.sessionPhase, .card, "still up - a control")
        card.engine.disarm()

        let moved = armed(0.2) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        let before = entries(moved).count
        moved.engine.handleTrip(.motion)
        wait("answered - a control") { moved.engine.sessionPhase == .watching }
        lose(moved)
        wait("moved, so with no alarm") { entries(moved).count == before + 1 }
        XCTAssertNil(moved.engine.escalation, "none - a control")
        XCTAssertEqual(entries(moved).last, Self.gone)
        moved.engine.disarm()
    }

    /// Long enough, but its timer has not come yet as the network returns, or as the right PIN is typed: it is written then. The disarm makes up no return.
    /// Red: nothing.
    func testOneWhoseTimerComesLateIsStillWritten() {
        let clock = Clock(), phone = armed(30, clock)
        lose(phone)
        clock.forward(40)
        find(phone)
        XCTAssertEqual(entries(phone), [Self.gone, Self.back(40)], "at its return")
        lose(phone)
        clock.forward(40)
        phone.engine.disarm()
        XCTAssertEqual(entries(phone), [Self.gone, Self.back(40), Self.gone], "at the PIN, with no return")
        let kinds = phone.store.events.compactMap(\.stateChange)   // newest first
        XCTAssertLessThan(kinds.firstIndex(of: "disarmed") ?? .max, kinds.firstIndex(of: Self.gone) ?? .min, "before \"disarmed\"")
        find(phone)
        XCTAssertEqual(entries(phone).count, 3, "and none once the session is over")
    }

    // MARK: - Beside the alarm

    /// A loss that sounded the alarm has its "Signal loss" and its return, however short it was, and no quiet entry. The fourth, which has no record, has no
    /// return either. Red: no return.
    func testALossWithItsAlarmHasItsReturnToo() {
        let phone = armed(0.2) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        for number in 1...4 {
            lose(phone)
            wait("alarm \(number) - a control") { phone.engine.escalation == .blackout }
            find(phone)
            XCTAssertNil(phone.engine.escalation, "over with the return - a control")
        }
        let three = ["Signal loss", Self.back(1)]
        XCTAssertEqual(entries(phone), three + three + three, "three with their returns, and the fourth with neither")
        phone.engine.disarm()
    }

    /// A trip sounds the alarm on a loss that has its quiet entry already: both names, and one return. On the third loss, whose entry says that it has none,
    /// there is none, though "Signal loss" follows it.
    func testATripOnALossThatIsWrittenAlready() {
        let clock = Clock(), phone = armed(30, clock) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        /// Lost, with Motion just before it so that the loss alone has no alarm, and long enough; then a touch, whose record cannot go out.
        func loseAndTouch() {
            phone.engine.handleTrip(.motion)
            wait("answered - a control") { phone.engine.sessionPhase == .watching }
            lose(phone)
            clock.forward(40)
            phone.engine.networkHasBeenGoneForLongForTesting()
            pump(2.1)   // past the two seconds between Wi-Fi and cellular
            phone.engine.handleTrip(.touch)
            wait("its alarm - a control") { phone.engine.escalation == .blackout }
        }
        for _ in 0..<2 {
            loseAndTouch()
            find(phone)
        }
        let both = [Self.gone, "Signal loss", Self.back(40)]
        XCTAssertEqual(entries(phone), both + both, "one return for both names")
        loseAndTouch()
        find(phone)
        XCTAssertEqual(entries(phone), both + both + [Self.last, "Signal loss"], "the third said that it has none")
        phone.engine.disarm()
    }

    /// The alarm's own check is asked first, whichever of the two timers comes first: a loss that sounds the alarm has no quiet entry beside it.
    func testTheAlarmIsAskedFirst() {
        let phone = armed(30) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        lose(phone)
        phone.engine.networkHasBeenGoneForLongForTesting()
        XCTAssertEqual(phone.engine.escalation, .blackout, "its alarm")
        XCTAssertEqual(entries(phone), ["Signal loss"])
        phone.engine.disarm()
    }

    /// Lost in one armed session and back in the next: the next one's log names no loss, so it has no return. A guard.
    func testALossOfAnEarlierSessionHasNoReturnInTheNext() {
        let clock = Clock(), phone = armed(30, clock)
        lose(phone)
        clock.forward(40)
        phone.engine.disarm()
        XCTAssertEqual(entries(phone), [Self.gone], "a control")
        Item290ArmedRig.arm(phone)
        clock.forward(40)
        find(phone)
        XCTAssertEqual(entries(phone), [Self.gone])
        phone.engine.disarm()
    }

    // MARK: - A network first reported after arming

    /// iOS's first report of a network comes after the phone was armed. Malinois had taken one as there, so the report changed nothing, and was not counted as a
    /// network seen: a loss before the first five-minute check left nothing. It counts now.
    func testAFirstReportCountsAsANetworkSeen() {
        let phone = phone(0.2)
        phone.engine.forgetTheNetworksFirstReportForTesting()
        Item290ArmedRig.arm(phone)
        lose(phone)
        pump(0.5)
        XCTAssertEqual(entries(phone), [], "a first report that there is none: none was seen - a control")
        phone.engine.disarm()
        find(phone)

        phone.engine.forgetTheNetworksFirstReportForTesting()
        Item290ArmedRig.arm(phone)
        find(phone)
        lose(phone)
        wait("seen, then lost") { entries(phone) == [Self.gone] }
        phone.engine.disarm()
    }

    // MARK: - The words, and who reads them

    /// The approved words; the last one's row shows every word, the others' one line; Home asks for the log to be read; and the owner's other devices know all
    /// three. Red: kinds this version does not know.
    func testTheWordsAndWhoReadsThem() {
        for (kind, words, lines) in [(Self.gone, "Network lost while armed", 1), (Self.back(250), "Network back after 4 min 10 s", 1),
                                     (Self.last, "Network lost again while armed: its return, and later losses that start no alarm, are not recorded in "
                                      + "this armed session", nil)] as [(String, String, Int?)] {
            let entry = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: kind)
            XCTAssertEqual(entry.sensorSummary, words)
            XCTAssertEqual(EventRow.summaryLineLimit(for: entry), lines, kind)
            XCTAssertNotEqual(EventRow.placeholderIcon(for: kind), EventRow.placeholderIcon(for: "a kind nobody knows"), kind)
            XCTAssertEqual(HomeAfterDisarm.place(ofKind: kind), .readTheLog, kind)
            let sent = CloudExfiltrator.makeStateRecord(entry, kind: kind, deviceName: "iPhone")
            XCTAssertEqual(CloudExfiltrator.stateEvent(from: sent)?.stateChange, kind, "another device reads \(kind)")
        }
    }
}
