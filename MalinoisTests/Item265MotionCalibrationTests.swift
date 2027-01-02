//
//  Item265MotionCalibrationTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 2 (docs/design/arming-share-settings.md, section 2; ADR 0115): Motion's estimate stays
//  today's calculation (the sample standard deviation from 2 readings up, bounded), its noise reset to the default at
//  each calibration's start; the bar it learned is recorded on the "armed" record in whole micro-g with the sensitivity,
//  signed with the record from its first revision; a raised bar is named on one criterion (W7 on the record, W9 on the
//  Calibrated card), shown rounded up (W8), and with 0 or 1 reading the card says so (W27). Written before the change,
//  red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265MotionCalibrationTests: XCTestCase {
    static let raisedWords = "Monitoring armed; Motion less sensitive: the phone was moving while it calibrated"
    static let raisedCard = "Unsteady: light bumps may not trip"
    static let notCalibrated = "Not calibrated: too few motion readings"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Motion")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265ArmingRig

    /// Part 2's table, each row's readings in full, its noise to the millionth of a g and its bar at Medium in micro-g.
    static let table: [(name: String, readings: [Double], noise: Double, bar: Int)] = [
        ("a still table", Array(repeating: 0.003, count: 30) + Array(repeating: 0.005, count: 30), 0.005000, 60000),
        ("one knock", Array(repeating: 0.004, count: 59) + [0.15], 0.018849, 94243),
        ("two knocks", Array(repeating: 0.004, count: 58) + [0.30, 0.30], 0.050000, 250000),
        ("a knock ringing", Array(repeating: 0.004, count: 56) + Array(repeating: 0.12, count: 4), 0.029180, 145898),
        ("a longer knock", Array(repeating: 0.004, count: 52) + Array(repeating: 0.10, count: 8), 0.032909, 164546),
        ("a bump", Array(repeating: 0.004, count: 48) + Array(repeating: 0.08, count: 12), 0.030657, 153283),
        ("three thumps", Array(repeating: 0, count: 57) + Array(repeating: 0.115, count: 3), 0.025275, 126376),
        ("six thumps", Array(repeating: 0, count: 54) + Array(repeating: 0.115, count: 6), 0.034791, 173956),
        ("eight thumps", Array(repeating: 0, count: 52) + Array(repeating: 0.115, count: 8), 0.039422, 197112),
        ("a faint hum", Array(repeating: 0, count: 30) + Array(repeating: 0.02, count: 30), 0.010084, 60000),
        ("an even hum", Array(repeating: 0.01, count: 30) + Array(repeating: 0.05, count: 30), 0.020169, 100844),
        ("an intermittent hum", Array(repeating: 0.005, count: 45) + Array(repeating: 0.115, count: 15), 0.048033, 240167),
        ("28, 31 and 1", Array(repeating: 0, count: 28) + Array(repeating: 0.02, count: 31) + [0.04], 0.010688, 60000),
        ("28, 30, 1 and 1", Array(repeating: 0, count: 28) + Array(repeating: 0.02, count: 30) + [0.04, 0.06], 0.012374, 61868),
        ("40 readings", Array(repeating: 0.004, count: 39) + [0.15], 0.023085, 115423),
        ("2 readings", [0.004, 0.15], 0.050000, 250000),
    ]

    // MARK: - The estimate, a pure function

    /// Every row of the table, the 40-reading row among them (-47): today's calculation, moved unchanged (controls).
    func testTheEstimateOnEveryRowOfTheTable() throws {
        for row in Self.table {
            let noise = try XCTUnwrap(MotionMonitor.noiseEstimate(row.readings), row.name)
            XCTAssertEqual(noise, row.noise, accuracy: 0.0000005, "\(row.name): the noise")
            XCTAssertEqual(MotionMonitor.joltBarMicroG(noise: noise, sensitivity: .medium), row.bar, "\(row.name): the bar")
        }
    }

    /// 0 and 1 reading make no estimate; 2 readings make one (controls).
    func testZeroOrOneReadingMakeNoEstimate() {
        XCTAssertNil(MotionMonitor.noiseEstimate([]))
        XCTAssertNil(MotionMonitor.noiseEstimate([0.15]))
        XCTAssertNotNil(MotionMonitor.noiseEstimate([0.004, 0.15]))
    }

    // MARK: - Through the monitor

    /// After an arm that learned a high noise, a calibration with 0 or 1 reading goes back to the default's bar (0.100 g
    /// at Medium) and learns none; 2 readings learn one. Red: the earlier arm's value carried.
    func testTheDefaultIsResetAtEachCalibration() {
        for count in [0, 1] {
            let monitor = MotionMonitor()
            monitor.sensitivity = .medium
            monitor.calibrateForTesting(readings: Self.table[2].readings)   // two knocks: the ceiling
            XCTAssertEqual(monitor.joltBar, 0.25, accuracy: 1e-9, "the earlier arm's bar")
            monitor.calibrateForTesting(readings: Array(repeating: 0.004, count: count))
            XCTAssertEqual(monitor.joltBar, 0.10, accuracy: 1e-9, "\(count) reading: the default's bar")
            XCTAssertNil(monitor.calibratedBar, "\(count) reading: none learned")
        }
        let monitor = MotionMonitor()
        monitor.sensitivity = .medium
        monitor.calibrateForTesting(readings: [0.004, 0.15])
        XCTAssertEqual(monitor.joltBar, 0.25, accuracy: 1e-9, "2 readings: an estimate (a control)")
    }

    // MARK: - Through the engine

    private func armed(readings: [Double], sensitivity: Sensitivity = .medium) -> Item265ArmingPhone {
        let phone = Rig.phone { $0.enabledSensors = [.touch, .motion]; $0.sensitivities[.motion] = sensitivity }
        phone.engine.motionMonitorForTesting?.calibrationReadingsForTesting = readings
        Rig.arm(phone)
        return phone
    }

    private func armedRecord(_ phone: Item265ArmingPhone) -> Event? {
        phone.store.events.first { $0.stateChange == "armed" && $0.armedSession == phone.engine.armedSessionName }
    }

    /// 2 readings or more: the armed record carries the bar and the sensitivity. Red: no facts.
    func testTheArmedRecordCarriesTheBarItLearned() throws {
        let phone = armed(readings: Self.table[0].readings)
        defer { phone.engine.disarm() }
        let record = try XCTUnwrap(armedRecord(phone))
        XCTAssertEqual(record.motionJoltBarMicroG, 60000)
        XCTAssertEqual(record.motionSensitivity, "medium")
        XCTAssertEqual(record.sensorSummary, "Monitoring armed", "not raised: today's words")
    }

    /// A knock during calibration: the raised bar recorded, the row's W7, and Share's sentence for that entry reads it
    /// too, as the record's summary (-67). Red: no facts.
    func testAKnockDuringCalibrationIsRecordedAndNamed() throws {
        let phone = armed(readings: Self.table[1].readings)
        defer { phone.engine.disarm() }
        let record = try XCTUnwrap(armedRecord(phone))
        XCTAssertEqual(record.motionJoltBarMicroG, 94243)
        XCTAssertEqual(record.sensorSummary, Self.raisedWords, "W7")
        let shared = record.shareSentence(timestamp: "Dec 5, 2026 at 2:15 PM")
        XCTAssertEqual(shared, "Malinois log entry on Dec 5, 2026 at 2:15 PM: " + Self.raisedWords + ".", "Share's sentence")
    }

    /// 0 or 1 reading after an arm that learned a high noise: no bar, W27 on the card, and since 1.17 the sensitivity
    /// alone, by which the entry says that the calibration got none, or too few (BACKLOG 290). Red: the earlier value
    /// carried, and the card's words of today; before 1.17, nothing recorded and "Monitoring armed"; one told as none.
    func testZeroOrOneReadingRecordNothingAndTheCardSaysSo() throws {
        for count in [0, 1] {
            let phone = Rig.phone { $0.enabledSensors = [.touch, .motion] }
            let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
            motion.calibrationReadingsForTesting = Self.table[2].readings
            Rig.arm(phone)
            phone.engine.disarm()
            motion.calibrationReadingsForTesting = Array(repeating: 0.004, count: count)
            Rig.arm(phone)
            let record = try XCTUnwrap(armedRecord(phone))
            XCTAssertNil(record.motionJoltBarMicroG, "\(count): no bar")
            XCTAssertEqual(record.motionSensitivity, "medium", "\(count): Motion was on")
            XCTAssertEqual(record.sensorSummary, count == 0 ? Item290MotionReadingsTests.armedWords : Item290MotionReadingsTests.tooFewWords, "\(count)")
            XCTAssertNil(EventRow.summaryLineLimit(for: record), "\(count): the row whole")
            XCTAssertEqual(phone.engine.lastCalibration?.motionQuality, Self.notCalibrated, "\(count): W27")
            XCTAssertEqual(motion.joltBar, 0.10, accuracy: 1e-9, "\(count): the default's bar")
            phone.engine.disarm()
        }
    }

    /// Two readings are enough: a bar, and the words without them (a guard: green before the change).
    func testTwoReadingsAreEnough() throws {
        let phone = armed(readings: [0.004, 0.004])
        defer { phone.engine.disarm() }
        let record = try XCTUnwrap(armedRecord(phone))
        XCTAssertNotNil(record.motionJoltBarMicroG, "a bar")
        XCTAssertEqual(record.sensorSummary, "Monitoring armed")
    }

    /// The facts are on the record when the store first writes it, so its first signed revision has them. Red: none.
    func testTheFactsAreThereAtTheFirstWrite() {
        let phone = Rig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.motionMonitorForTesting?.calibrationReadingsForTesting = Self.table[1].readings
        var firstWrites: [Event] = []
        phone.store.onDurableWrite = { _, events, _ in
            if firstWrites.isEmpty, let armed = events.first(where: { $0.stateChange == "armed" }) { firstWrites.append(armed) }
        }
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertTrue(Rig.pump(until: { !firstWrites.isEmpty }, timeout: 3), "the write")
        XCTAssertEqual(firstWrites.first?.motionJoltBarMicroG, 94243, "in the first write of the record")
    }

    /// The card on the row's criterion: a noise of 0.015 g at Medium raises the bar (0.075 g), so W9. Red: "Stable".
    func testTheCardUsesTheRowsCriterion() {
        let phone = armed(readings: Array(repeating: 0, count: 30) + Array(repeating: 0.03, count: 30))   // noise ≈ 0.0151
        defer { phone.engine.disarm() }
        XCTAssertEqual(phone.engine.lastCalibration?.motionQuality, Self.raisedCard)
    }

    /// The owner armed once with the phone in the hand or on a shaking table. The next arm, on a quiet table, starts afresh: were the
    /// readings of the first still there, Motion would take a harder knock in every later armed session until Malinois is closed, and a
    /// light touch on the phone would go unnoticed. The second calibration gets no readings here, so whatever it learned it had from the
    /// first (BACKLOG 290, the audit's 81).
    func testACalibrationKeepsNoReadingOfAnEarlierOne() throws {
        let phone = armed(readings: Self.table[2].readings)   // two knocks: the highest bar
        XCTAssertEqual(armedRecord(phone)?.motionJoltBarMicroG, 250_000, "the first arm's bar - a control")
        phone.engine.disarm()
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        motion.calibrationReadingsForTesting = nil   // what the monitor itself holds, and the Simulator gives it none
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let record = try XCTUnwrap(armedRecord(phone))
        XCTAssertNil(record.motionJoltBarMicroG, "nothing learned from the first arm")
        XCTAssertEqual(motion.joltBar, 0.10, accuracy: 1e-9, "the bar without a calibration")
    }

    /// An arm that learned a raised bar, then an arm with Motion off: the new "armed" record has neither fact and reads
    /// as today (a guard; Gemini 4 Neon's mutation 2: the earlier bar on the record).
    func testAnArmWithMotionOffRecordsNoBar() throws {
        let phone = armed(readings: Self.table[1].readings)
        phone.engine.disarm()
        phone.settings.enabledSensors = [.touch]
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let record = try XCTUnwrap(armedRecord(phone))
        XCTAssertNil(record.motionJoltBarMicroG, "no bar")
        XCTAssertNil(record.motionSensitivity, "no sensitivity")
        XCTAssertEqual(record.sensorSummary, "Monitoring armed")
    }

    // MARK: - The record's facts and what they show

    private func armRecord(bar: Int?, sensitivity: String?, mirrored: Bool = false) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: "armed")
        event.motionJoltBarMicroG = bar
        event.motionSensitivity = sensitivity
        if mirrored { event.sourceDevice = "iPad" }
        return event
    }

    /// The signed form: without the facts, today's members exactly (a control); with them, two members last, a whole
    /// number and a string. Red: not signed.
    func testTheSignedFormAddsTwoMembersLastOnlyWhenPresent() {
        let plain = armRecord(bar: nil, sensitivity: nil)
        XCTAssertEqual(plain.evidenceFacts.map(\.key),
                       ["startDate", "endDate", "triggeredSensors", "stateChange", "interrupted", "interruptionCause",
                        "sustainedCount", "wrongPINCount", "cancelCount", "ownerAttributed", "capturedOffline", "thermalState",
                        "captureFailure", "captureFailuresByCamera", "primaryCamera", "primaryDuration", "secondaryCamera",
                        "secondaryDuration", "mediaDiscarded"], "today's form")
        let sampled = armRecord(bar: 94243, sensitivity: "medium")
        XCTAssertEqual(Array(sampled.evidenceFacts.suffix(2).map(\.key)), ["motionJoltBarMicroG", "motionSensitivity"])
        XCTAssertEqual(sampled.evidenceFacts.suffix(2).map(\.value), [.int(94243), .string("medium")])
        XCTAssertEqual(Array(sampled.evidenceFacts.dropLast(2).map(\.key)), plain.evidenceFacts.map(\.key))
        // By the bytes signed (the end look's astra-22): the record without the facts as before 1.15, and with them its
        // bytes and the two members last.
        let plainBytes = TestApp.text(EvidenceJSON.object(plain.evidenceFacts).bytes)
        XCTAssertEqual(plainBytes, #"{"startDate":1793000000000,"endDate":1793000000000,"triggeredSensors":[],"#
            + #""stateChange":"armed","interrupted":false,"interruptionCause":null,"sustainedCount":null,"#
            + #""wrongPINCount":null,"cancelCount":null,"ownerAttributed":false,"capturedOffline":false,"thermalState":null,"#
            + #""captureFailure":null,"captureFailuresByCamera":null,"primaryCamera":null,"primaryDuration":null,"#
            + #""secondaryCamera":null,"secondaryDuration":null,"mediaDiscarded":false}"#, "as before 1.15")
        XCTAssertEqual(TestApp.text(EvidenceJSON.object(sampled.evidenceFacts).bytes),
                       String(plainBytes.dropLast()) + #","motionJoltBarMicroG":94243,"motionSensitivity":"medium"}"#)
    }

    /// "Raised" on the stored whole micro-g: 60000 at Medium is not, 60001 is; the screen's figure rounded up (-31).
    /// Red: never raised, no figure.
    func testRaisedAndTheFigureOnTheStoredMicroG() {
        XCTAssertFalse(armRecord(bar: 60000, sensitivity: "medium").motionBarRaised, "the floor")
        XCTAssertTrue(armRecord(bar: 60001, sensitivity: "medium").motionBarRaised, "a micro-g above it")
        XCTAssertEqual(armRecord(bar: 60000, sensitivity: "medium").motionBarLine, "Trips on a jolt above 0.060 g or a tilt of 3.0°")
        XCTAssertEqual(armRecord(bar: 60001, sensitivity: "medium").motionBarLine, "Trips on a jolt above 0.061 g or a tilt of 3.0°")
        XCTAssertEqual(armRecord(bar: 94243, sensitivity: "medium").motionBarLine, "Trips on a jolt above 0.095 g or a tilt of 3.0°")
    }

    /// A bar no motion can earn, above 1 g, as a damaged or crafted record on this phone could carry: not read, so not
    /// raised and no figure (the end look's astra-15). Red: read; its figure's rounding overflows at the largest value,
    /// which is why that figure is read only once the bar is refused (a trap would end the run, not fail the test).
    func testABarAboveOneGIsNotRead() {
        let large = armRecord(bar: 1_000_001, sensitivity: "medium")
        XCTAssertFalse(large.motionBarRaised, "1,000,001 micro-g: not raised")
        XCTAssertNil(large.motionBarLine, "1,000,001 micro-g: no figure")
        let largest = armRecord(bar: Int.max, sensitivity: "medium")
        XCTAssertFalse(largest.motionBarRaised, "the largest: not raised")
        if !largest.motionBarRaised { XCTAssertNil(largest.motionBarLine, "the largest: no figure") }
    }

    /// Two 0.06 g arm records, Medium at its floor and High with a learned 0.020 g, read after the live sensitivity
    /// changed: each from its own sensitivity, the first not raised and the second raised, whole in the log. Red.
    func testEachRecordReadsItsOwnSensitivity() {
        let medium = armRecord(bar: 60000, sensitivity: "medium")
        let high = armRecord(bar: 60000, sensitivity: "high")
        XCTAssertEqual(medium.sensorSummary, "Monitoring armed")
        XCTAssertEqual(high.sensorSummary, Self.raisedWords)
        XCTAssertEqual(high.motionBarLine, "Trips on a jolt above 0.060 g or a tilt of 1.5°")
        XCTAssertEqual(EventRow.summaryLineLimit(for: medium), 1, "today's row")
        XCTAssertNil(EventRow.summaryLineLimit(for: high), "the raised row whole at any text size")
    }

    /// No figures on an arm record from before 1.15, without an estimate, with Motion off, or another device's copy
    /// (controls).
    func testNoFiguresWithoutTheFacts() {
        XCTAssertNil(armRecord(bar: nil, sensitivity: nil).motionBarLine, "before 1.15, no estimate, or Motion off")
        XCTAssertNil(armRecord(bar: 94243, sensitivity: "medium", mirrored: true).motionBarLine, "a copy")
        XCTAssertEqual(armRecord(bar: 94243, sensitivity: "medium", mirrored: true).sensorSummary, "Monitoring armed",
                       "a copy's row as today")
    }

    // MARK: - The measurements' seam (part 2 (e))

    /// A DEBUG build saves a calibration's readings, and the readings compared while armed, each with its time, to a file
    /// a test reads back. Red: no file.
    func testTheMeasurementSeamSavesTheReadings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MalinoisItem265Readings-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        MotionReadingsRecorder.folderForTesting = folder
        MotionReadingsRecorder.testSensorsRunning = false   // whatever an earlier test left running
        defer { MotionReadingsRecorder.folderForTesting = nil }
        let monitor = MotionMonitor()
        monitor.calibrateForTesting(readings: [0.004, 0.15, 0.004])
        monitor.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
        monitor.sampleForTesting(gravity: (0, 0, -1), accel: 0.02, at: Date())
        MotionReadingsRecorder.flush()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        XCTAssertFalse(files.isEmpty, "a file saved")
        let text = try files.map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.joined()
        XCTAssertTrue(text.contains("calibration"), "the calibration's readings: \(text)")
        XCTAssertTrue(text.contains("0.150000"), "a reading")
        XCTAssertTrue(text.contains("armed"), "and the armed readings")
        XCTAssertTrue(text.contains("0.020000"))
    }

    /// Test Sensors, which runs Motion while disarmed, saves no readings: its calibration starts no file; an arm after it
    /// starts one, with its armed readings (the end look's astra-13). Red: Test Sensors' calibration started a file.
    func testTestSensorsSavesNoReadings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MalinoisItem265Readings-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        MotionReadingsRecorder.folderForTesting = folder
        MotionReadingsRecorder.testSensorsRunning = false   // whatever an earlier test left running
        defer { MotionReadingsRecorder.folderForTesting = nil }
        func files() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
        let phone = Rig.phone { $0.enabledSensors = [.touch, .motion] }
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        motion.calibrationReadingsForTesting = Self.table[0].readings
        phone.engine.startDryRun()
        XCTAssertTrue(Rig.pump(until: { phone.engine.lastCalibration != nil }, timeout: 8), "Test Sensors calibrated")
        motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))   // a still phone: no trip
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.02, at: Date())
        phone.engine.stopDryRun()
        MotionReadingsRecorder.flush()
        XCTAssertEqual(files(), [], "no file from Test Sensors")
        Rig.arm(phone)
        motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.02, at: Date())
        MotionReadingsRecorder.flush()
        phone.engine.disarm()
        let saved = files()
        XCTAssertEqual(saved.count, 1, "the armed session's file alone")
        let text = try saved.map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.joined()
        XCTAssertTrue(text.contains("\narmed,"), "its armed readings: \(text)")
    }
}
