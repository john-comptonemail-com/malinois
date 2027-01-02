//
//  Item248RoundLTests.swift
//  MalinoisTests
//
//  BACKLOG item 248's first everyday item, round l (ADR 0101; the owner, 2026-11-20: "a, a, a, wording approved"): the
//  arm check, one list on the arming screens of what won't work in the armed session about to start, problems first; a
//  second tap, "Arm anyway", only while the event log can't be saved; an iCloud refusal kept through the arm, with a
//  full iCloud named plainly (item 255's M4); the low-volume warning wherever a siren can sound (item 252's mythos-B7
//  (c)); and Home's notification line reading Time Sensitive, the Scheduled Summary and sounds (item 253's N3). Written
//  before the change, red at that commit; the tests named as guards pass on both sides.
//

import XCTest
import CloudKit
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundLTests: XCTestCase {

    /// The one-time screen before an arm, acknowledged for these tests and put back after (the onboarding flags are not
    /// among those `TestIsolation` clears): Start countdown then goes to the countdown at once, as on a phone that has
    /// armed before (`FirstArmBriefing.partsDue`). Unsafe by the promise that XCTest calls `setUp`, the test and
    /// `tearDown` one after another on the main thread, and nothing else touches it.
    nonisolated(unsafe) private var briefingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248L")
        emergencyCallsPart()   // acknowledged: its tests are in Item290SecondRoundTests
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
    }

    override func tearDown() {
        restoreFolderPermissions()
        TestIsolation.tearDown()
        if briefingFlags.count == 5 {
            OnboardingState.acknowledgedDisarmBriefing = briefingFlags[0]
            OnboardingState.acknowledgedGuidedAccessBriefing = briefingFlags[1]
            OnboardingState.acknowledgedVoiceControlBriefing = briefingFlags[2]
            OnboardingState.acknowledgedSideButtonBriefing = briefingFlags[3]
            OnboardingState.acknowledgedNoDeleteBriefing = briefingFlags[4]
        }
        super.tearDown()
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
    }

    /// An engine with no camera or microphone tripwire (no permission notices on the Simulator), its volume and passcode
    /// stood in so the Simulator's own leave no line, a minute's countdown, and the connection as the test says.
    private func makeRig(cloud: CloudExfiltrator = CloudExfiltrator(), online: Bool = true,
                         configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        settings.jammingResponse = true
        settings.enabledSensors = [.touch, .motion]
        configure(settings)
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: online)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        return Rig(engine: engine, store: store, settings: settings)
    }

    /// The alert setup's calls, as round k's tests stand them in.
    private final class AlertCalls {
        var savesFail = false
        var setupsFinished = 0
    }

    /// An installation verified for "account-a", with iCloud's answers stood in so the Simulator's missing container is
    /// never asked: the account, the subscriptions (a save fails while `savesFail`), and reads that end at their short
    /// deadline. Returns the enrollment, for a test that binds a record of its own.
    private func makeVerifiedRig(configure: (AppSettings) -> Void = { _ in }) async throws
        -> (Rig, CloudExfiltrator, CloudEnrollment, AlertCalls) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let calls = AlertCalls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in !calls.savesFail }
        cloud.automaticSetupFinishedForTesting = { calls.setupsFinished += 1 }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        let rig = makeRig(cloud: cloud) { $0.notifyOtherDevices = true; configure($0) }
        return (rig, cloud, enrollment, calls)
    }

    /// The folder whose permissions a test took away, put back by `tearDown` before the folder is removed. Unsafe by the
    /// same promise as `briefingFlags`.
    nonisolated(unsafe) private var lockedFolder: (url: URL, permissions: Any)?

    nonisolated private func restoreFolderPermissions() {
        guard let locked = lockedFolder else { return }
        try? FileManager.default.setAttributes([.posixPermissions: locked.permissions], ofItemAtPath: locked.url.path)
        lockedFolder = nil
    }

    /// The event log's writes fail, as on a full disk: a record saved, then the store's folder made read-only and
    /// another record added, whose write fails (item 166's codex-27's way).
    private func makeTheLogFail(_ store: EventStore) async throws {
        let first = Date()
        store.add(Event(startDate: first, endDate: first, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        lockedFolder = (root, permissions)
        let second = Date()
        store.add(Event(startDate: second, endDate: second, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let failed = await waitUntil(timeout: 5) { store.persistDegraded }
        XCTAssertTrue(failed, "the log's write must actually fail")
    }

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// The list's words, the alarm's own siren line left out (its symbol): these tests are of the other lines, and since
    /// 1.16 that line shows in every mode with the switch on, with tests of its own (`Item276AlarmWordsTests`, which reads
    /// it whole beside every warning, and the display rule's here).
    private func texts(_ input: ArmCheck.Input) -> [String] { otherLines(input).map(\.text) }

    /// The list's lines but the alarm's own siren line (BACKLOG 276's mythos-8).
    private func otherLines(_ input: ArmCheck.Input) -> [ArmCheck.Line] {
        ArmCheck.lines(input).filter { $0.systemImage != "speaker.wave.2" }
    }

    /// The alarm's whole line, last and grey, as the approved display rule gives it for `input`: its mode's words, and the
    /// failed send's sentence with backup on where iCloud exists; nil with the switch off. The tests that read the
    /// other lines check it beside them too (gpt6.3-astra-f4x6).
    private func alarmRow(_ input: ArmCheck.Input) -> ArmCheck.Line? {
        guard input.alarmOn else { return nil }
        typealias Words = Item276AlarmWordsTests
        let upload = input.backupOn && !input.cloudUnavailable
        let siren = upload ? Words.sirenModeLineWithUploads : Words.sirenModeLine, quiet = upload ? Words.armingLineWithUploads : Words.armingLine
        return ArmCheck.Line(.grey, input.mode == .siren ? siren : quiet, systemImage: "speaker.wave.2")
    }

    /// Checks the list's last line is the alarm's whole line for `input` (or, with the switch off, no alarm line at all).
    private func assertTheAlarmsRowLast(_ input: ArmCheck.Input, file: StaticString = #filePath, line: UInt = #line) {
        let lines = ArmCheck.lines(input)
        if let row = alarmRow(input) {
            XCTAssertEqual(lines.last, row, "the alarm's whole line, last", file: file, line: line)
        } else {
            XCTAssertFalse(lines.contains { $0.systemImage == "speaker.wave.2" }, "no alarm line", file: file, line: line)
        }
    }

    private func input(_ change: (inout ArmCheck.Input) -> Void) -> ArmCheck.Input {
        var input = ArmCheck.Input()
        change(&input)
        return input
    }

    // MARK: - The list's lines, state by state (ADR 0101)

    /// Guard: a phone with nothing to warn about has no line but the alarm's grey one (since 1.16 in every mode with the
    /// switch on, BACKLOG 276's mythos-8), and the list says "Nothing to fix.". Red at feature 4's task 2: no line; at its
    /// end look's round: the words before the round.
    func testWithNothingWrongTheListSaysNothingToFix() {
        let lines = ArmCheck.lines(ArmCheck.Input())
        let siren = Item276AlarmWordsTests.sirenModeLineWithUploads
        XCTAssertEqual(lines, [ArmCheck.Line(.grey, siren, systemImage: "speaker.wave.2")])
        XCTAssertTrue(ArmCheck.showsNothingToFix(lines))
        XCTAssertTrue(ArmCheck.Risks().isEmpty, "nothing asks again")
    }

    /// An event log that can be neither read nor set aside is the first line, in red, in Home's words, and asks again.
    /// Red: no list.
    func testAnEventLogThatCannotBeReadIsTheFirstLineInRedAndAsksArmAnyway() {
        let unreadable = input { $0.logUnreadable = true; $0.alarmOn = false }
        let lines = ArmCheck.lines(unreadable)
        XCTAssertEqual(lines.first, ArmCheck.Line(.red, HomeView.logUnreadableNotice,
                                                  systemImage: "externaldrive.badge.exclamationmark"))
        XCTAssertFalse(ArmCheck.showsNothingToFix(lines))
        XCTAssertFalse(ArmCheck.Risks(logUnreadable: true).isEmpty, "Start countdown asks again")
    }

    /// An event log whose writes fail is in red, in Home's words, and asks again. Red: no list, and nothing asks.
    func testAnEventLogThatIsNotSavingIsInRedAndAsksArmAnyway() {
        let failing = input { $0.logNotSaving = true }
        XCTAssertEqual(otherLines(failing).map(\.level), [.red])
        XCTAssertEqual(texts(failing), [HomeView.logNotice])
        XCTAssertFalse(ArmCheck.Risks(logNotSaving: true).isEmpty)
    }

    /// Under 1 GB of free storage is warned in the owner's words (choice 2 (a)); 1 GB is not, and a look that failed or
    /// never ran warns of nothing. Red: no code reads the storage.
    func testLessThan1GBOfFreeStorageIsWarnedAndAnUnreadLookIsNot() {
        XCTAssertEqual(texts(input { $0.freeStorageBytes = 999_999_999 }), [ArmCheck.lowStorageLine])
        XCTAssertEqual(texts(input { $0.freeStorageBytes = 1_000_000_000 }), [])
        XCTAssertEqual(texts(input { $0.freeStorageBytes = nil }), [])
        XCTAssertTrue(ArmCheck.storageIsLow(0))
        XCTAssertFalse(ArmCheck.storageIsLow(nil))
    }

    /// The journal's line, in Home's words, shows only while the log itself is saving, as on Home (item 220).
    /// Red: no list.
    func testTheJournalsLineShowsOnlyWhileTheLogIsSaving() {
        XCTAssertEqual(texts(input { $0.journalFailing = true }), [HomeView.journalNotice])
        XCTAssertEqual(texts(input { $0.journalFailing = true; $0.logNotSaving = true }), [HomeView.logNotice])
    }

    /// Settings reset to their defaults at the load are on the list, in Home's words. Red: no list.
    func testASettingsResetIsOnTheList() {
        XCTAssertEqual(texts(input { $0.settingsWereReset = true }), [HomeView.settingsResetNotice])
    }

    /// An installation that has not verified iCloud access, with new events tied to no account, says nothing will
    /// upload or alert (item 252's mythos-A1; N4); verified, or with new events waiting for the verified account, it
    /// does not, nor in a build with no iCloud. Red: no list.
    func testAnUnverifiedICloudSaysNothingWillUploadOrAlert() {
        XCTAssertEqual(texts(input { $0.verified = false; $0.newEventsBound = false }), [ArmCheck.iCloudNotVerifiedLine])
        XCTAssertEqual(texts(input { $0.verified = false; $0.newEventsBound = true }), [])
        XCTAssertEqual(texts(input { $0.verified = false; $0.newEventsBound = false; $0.cloudUnavailable = true }), [])
    }

    /// No iCloud account to use says evidence stays here (N6), in place of asking for a verification it cannot make; on
    /// an installation never verified, what is recorded stays here for good, in the owner's line of round m2
    /// (gpt-6.2-astra-m.4). Red: no list.
    func testNoICloudAccountSaysEvidenceStaysHereInPlaceOfAskingToVerify() {
        XCTAssertEqual(texts(input { $0.accountUnavailable = true }), [ArmCheck.iCloudUnavailableLine])
        XCTAssertEqual(texts(input { $0.accountUnavailable = true; $0.verified = false; $0.newEventsBound = false }),
                       [ArmCheck.iCloudUnavailableUnverifiedLine])
        XCTAssertTrue(ArmCheck.accountUnavailable(.noAccount))
        XCTAssertTrue(ArmCheck.accountUnavailable(.restricted))
        XCTAssertTrue(ArmCheck.accountUnavailable(.error("x")))
        XCTAssertFalse(ArmCheck.accountUnavailable(.unknown), "still checking is no answer")
        XCTAssertFalse(ArmCheck.accountUnavailable(.available))
    }

    /// With backup off the list has the backup line and no other iCloud line, whatever is wrong with iCloud: nothing uploads.
    func testWithBackupOffTheListHasItsLineAndNoOtherICloudLine() {
        let off = input {
            $0.backupOn = false; $0.verified = false; $0.newEventsBound = false; $0.uploadRefused = true
            $0.alertsOn = false; $0.alertSetupOwed = true; $0.accountUnavailable = true; $0.iCloudChecking = true
        }
        XCTAssertEqual(texts(off), [MonitoringEngine.backupOffNotice])
        XCTAssertFalse(ArmCheck.showsICloudChecking(off))
    }

    /// A log that could not be read is frozen: beside "new events aren't being saved" nothing says that the log "is saving normally", though the journal's failing alone is
    /// known. Home asks the same rule. Red: both stood there.
    func testAFrozenLogIsNotSaidToBeSavingNormally() {
        XCTAssertEqual(texts(input { $0.journalFailing = true }), [HomeView.journalNotice], "a control")
        XCTAssertEqual(texts(input { $0.journalFailing = true; $0.logUnreadable = true }), [HomeView.logUnreadableNotice])
    }

    /// Backup off says so in its words and, with Cross-device alerts on, that the other devices are not alerted (N5, a
    /// line of its own after it); with alerts off, only the backup line. Red: no list.
    func testBackupOffSaysTheOtherDevicesAreNotAlertedWhileAlertsAreOn() {
        XCTAssertEqual(texts(input { $0.backupOn = false }), [MonitoringEngine.backupOffNotice, ArmCheck.backupOffNoAlertsLine])
        XCTAssertEqual(texts(input { $0.backupOn = false; $0.alertsOn = false }), [MonitoringEngine.backupOffNotice])
    }

    /// A refused upload is on the list, a full iCloud named plainly (N7) and any other refusal in Home's words; with
    /// backup off there is no refusal line, nothing being able to retry it. Red: no list.
    func testARefusedUploadIsOnTheListAndAFullICloudIsNamedPlainly() {
        XCTAssertEqual(texts(input { $0.uploadRefused = true; $0.refusedForQuota = true }), [ArmCheck.iCloudFullLine])
        XCTAssertEqual(texts(input { $0.uploadRefused = true }), [HomeView.uploadRefusedNotice])
        XCTAssertEqual(texts(input { $0.uploadRefused = true; $0.refusedForQuota = true; $0.backupOn = false }),
                       [MonitoringEngine.backupOffNotice, ArmCheck.backupOffNoAlertsLine])
    }

    /// Cross-device alerts off is on the list (N8). Red: no list.
    func testCrossDeviceAlertsOffIsOnTheList() {
        XCTAssertEqual(texts(input { $0.alertsOn = false }), [ArmCheck.alertsOffLine])
        // The switch is this iPhone's, and the alerts are the account's: another device can have set them up again.
        XCTAssertEqual(ArmCheck.alertsOffLine, "Cross-device alerts are off on this iPhone, so your other devices may not be told of a tamper.")
    }

    /// An alert setup that did not finish is on the list (N9; item 253's N2), unless another line already says why the
    /// other devices are not alerted: no network, no account, no verification, or the switch off. Red: no list.
    func testAnAlertSetupNotYetDoneIsOnTheListOnlyWhenNothingElseExplainsIt() {
        let cases: [(inout ArmCheck.Input) -> Void] = [
            { $0.alertSetupOwed = true }, { $0.alertSetupOwed = true; $0.online = false },
            { $0.alertSetupOwed = true; $0.accountUnavailable = true },
            { $0.alertSetupOwed = true; $0.verified = false; $0.newEventsBound = false },
            { $0.alertSetupOwed = true; $0.alertsOn = false }, { $0.alertSetupOwed = true; $0.cloudUnavailable = true }
        ]
        for change in cases { assertTheAlarmsRowLast(input(change)) }   // beside each, the alarm's whole line (f4x6)
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true }), [ArmCheck.alertSetupOwedLine])
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true; $0.online = false }),
                       [ArmCheck.noNetworkUploadsLine, ArmCheck.noNetworkAlarmLine])
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true; $0.accountUnavailable = true }),
                       [ArmCheck.iCloudUnavailableLine])
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true; $0.verified = false; $0.newEventsBound = false }),
                       [ArmCheck.iCloudNotVerifiedLine])
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true; $0.alertsOn = false }), [ArmCheck.alertsOffLine])
        XCTAssertEqual(texts(input { $0.alertSetupOwed = true; $0.cloudUnavailable = true }), [ArmCheck.alertSetupOwedLine],
                       "a build with no iCloud says it too: its setup never finishes")
    }

    /// With no network, uploads and alerts wait (N10, its first sentence, with backup on), and so does the alarm
    /// on signal loss (its second, backup on or off, with the alarm on: ADR 0100's decision 4; item 255's M8).
    /// Red: no list.
    func testWithNoNetworkUploadsAndTheSignalLossAlarmWait() {
        let cases: [(inout ArmCheck.Input) -> Void] = [
            { $0.online = false }, { $0.online = false; $0.alarmOn = false }, { $0.online = false; $0.backupOn = false }
        ]
        for change in cases { assertTheAlarmsRowLast(input(change)) }   // beside each, the alarm's whole line (f4x6)
        XCTAssertEqual(texts(input { $0.online = false }), [ArmCheck.noNetworkUploadsLine, ArmCheck.noNetworkAlarmLine])
        XCTAssertEqual(texts(input { $0.online = false; $0.alarmOn = false }),
                       [ArmCheck.noNetworkUploadsLine])
        XCTAssertEqual(texts(input { $0.online = false; $0.backupOn = false }),
                       [MonitoringEngine.backupOffNotice, ArmCheck.backupOffNoAlertsLine, ArmCheck.noNetworkAlarmLine])
    }

    /// Alarm on suspected attack off is not on the list since 1.17, where a new install starts with it off: a new owner would be warned at every arm (BACKLOG
    /// 290's step 6; it was there from 1.14 on: N11, item 252's mythos-B1). Red: its line.
    func testTheAlarmSwitchOffIsNotOnTheList() {
        XCTAssertEqual(texts(input { $0.alarmOn = false }), [])
    }

    /// In Alert and Stealth with the alarm on, the siren on signal loss is the last line, in grey (N12), and the list
    /// still says "Nothing to fix."; with the alarm off, no such line. Red: no list. Since 1.16 (BACKLOG 276's mythos-8),
    /// with backup on, the line names a failed send too, and Siren mode has a line of its own; red at feature 4's
    /// task 2 and at its end look's round.
    func testInAlertAndStealthTheSirenOnSignalLossIsTheLastLineInGrey() {
        let full = Item276AlarmWordsTests.armingLineWithUploads
        for mode in [ResponseMode.alert, .stealth] {
            let lines = ArmCheck.lines(input { $0.mode = mode })
            XCTAssertEqual(lines, [ArmCheck.Line(.grey, full, systemImage: "speaker.wave.2")], "\(mode), on Pro with backup on")
            XCTAssertTrue(ArmCheck.showsNothingToFix(lines), "a grey line is no problem")
        }
        XCTAssertEqual(ArmCheck.lines(input { $0.mode = .siren }),
                       [ArmCheck.Line(.grey, Item276AlarmWordsTests.sirenModeLineWithUploads, systemImage: "speaker.wave.2")],
                       "Siren mode on Pro with backup on: its own line, a failed upload in it (BACKLOG 276's mythos-8)")
        XCTAssertEqual(texts(input { $0.mode = .alert; $0.alarmOn = false }), [])
    }

    /// The arming screens' notices move into the list in their words: the low volume, the camera, the microphone, the
    /// camera permission under Guided Access (with its title, in place of the camera notice), Guided Access off for
    /// this arm and no device passcode. Red: no list.
    func testTheArmingScreensNoticesKeepTheirWordsInTheList() {
        XCTAssertEqual(texts(input { $0.volumeLow = true }), [ArmCheck.lowVolumeLockedLine], "under Guided Access (1.18)")
        XCTAssertEqual(texts(input { ($0.volumeLow, $0.guidedAccessOn) = (true, false) }), [ArmCheck.lowVolumeLine], "and without it")
        XCTAssertEqual(texts(input { $0.cameraNotice = "the camera's notice" }), ["the camera's notice"])
        let blocked = otherLines(input { $0.cameraAskBlocked = true; $0.cameraNotice = "the camera's notice" })
        XCTAssertEqual(blocked, [ArmCheck.Line(.orange, ArmCheck.cameraAskLine(), systemImage: "camera.badge.ellipsis",
                                               title: ArmCheck.cameraAskTitle)])
        XCTAssertEqual(texts(input { $0.audioNotice = "the microphone's notice" }), ["the microphone's notice"])
        XCTAssertEqual(texts(input { $0.unconfined = true }), [ArmingView.unconfinedWarning])
        XCTAssertEqual(texts(input { $0.noPasscodeWarning = "no passcode" }), ["no passcode"])
    }

    /// The list goes red, then orange in its order (storage and log, settings, iCloud, alerts, network, siren, camera
    /// and microphone, Guided Access and passcode), then grey. Red: no list.
    func testTheListGoesRedThenOrangeThenGrey() {
        let everything = input {
            $0.logUnreadable = true; $0.logNotSaving = true; $0.journalFailing = true; $0.freeStorageBytes = 1
            $0.settingsWereReset = true; $0.uploadRefused = true; $0.refusedForQuota = true; $0.alertSetupOwed = true
            $0.volumeLow = true; $0.cameraNotice = "camera"; $0.audioNotice = "microphone"; $0.unconfined = true
            $0.noPasscodeWarning = "passcode"; $0.mode = .stealth
        }
        // The setup-owed line is left out beside the full-iCloud line, which says why the other devices are not alerted
        // (ADR 0101's decision 2; round m2, item 252's gpt-6.2-astra look).
        XCTAssertEqual(texts(everything), [
            HomeView.logUnreadableNotice, HomeView.logNotice, ArmCheck.lowStorageLine, HomeView.settingsResetNotice,
            ArmCheck.iCloudFullLine, ArmCheck.lowVolumeLockedLine, "camera", "microphone",
            ArmingView.unconfinedWarning, "passcode"
        ])
        let levels = ArmCheck.lines(everything).map(\.level)
        XCTAssertEqual(levels, levels.sorted(), "red, then orange, then grey")
        XCTAssertEqual(levels.first, .red)
        XCTAssertEqual(levels.last, .grey)
    }

    /// With no full iCloud beside it, the alert setup's line takes its place among the orange lines, after the settings'
    /// line and before the siren's lines, the list still red, then orange, then grey. Item 248's test gap (round l's order
    /// test, which since round m2 has a full iCloud beside which the setup line is not listed), written with BACKLOG 265's
    /// group 4.
    func testTheSetupLineTakesItsPlaceAmongTheOrangeLines() {
        let owed = input { $0.settingsWereReset = true; $0.alertSetupOwed = true; $0.volumeLow = true; $0.mode = .stealth }
        XCTAssertEqual(texts(owed), [HomeView.settingsResetNotice, ArmCheck.alertSetupOwedLine, ArmCheck.lowVolumeLockedLine])
        let levels = ArmCheck.lines(owed).map(\.level)
        XCTAssertEqual(levels, levels.sorted(), "orange, then grey")
    }

    // MARK: - Where a siren can sound (item 252's mythos-B7 (c))

    /// A siren can sound in Siren mode, and in every mode with Alarm on suspected attack on. Red: Siren mode only.
    func testASirenCanSoundInEveryModeWithTheAlarmOn() {
        XCTAssertTrue(ResponseTable.aSirenCanSound(in: .alert, switchIsOn: true))
        XCTAssertTrue(ResponseTable.aSirenCanSound(in: .stealth, switchIsOn: true))
        XCTAssertTrue(ResponseTable.aSirenCanSound(in: .siren, switchIsOn: false))
        XCTAssertFalse(ResponseTable.aSirenCanSound(in: .alert, switchIsOn: false))
        XCTAssertFalse(ResponseTable.aSirenCanSound(in: .stealth, switchIsOn: false))
    }

    /// The low-volume warning shows in Alert mode with the alarm on, read at the ARM tap. Red: Siren mode only.
    func testTheLowVolumeWarningShowsInAlertModeWithTheAlarmOn() {
        let rig = makeRig { $0.responseMode = .alert; $0.jammingResponse = true }
        rig.engine.outputVolumeForTesting = { 0.1 }
        rig.engine.beginArming()
        XCTAssertTrue(rig.engine.sirenVolumeLow, "the alarm on signal loss can sound the siren in Alert mode")
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmCheck.lowVolumeLine), "and the list says so")
        rig.engine.cancelArming()
    }

    /// Guard: where no siren can sound the volume is not warned of, and in Siren mode it still is.
    func testTheLowVolumeWarningFollowsWhetherASirenCanSound() {
        let quiet = makeRig { $0.responseMode = .stealth; $0.jammingResponse = false }
        quiet.engine.outputVolumeForTesting = { 0.1 }
        quiet.engine.beginArming()
        XCTAssertFalse(quiet.engine.sirenVolumeLow, "no siren in this armed session")
        quiet.engine.cancelArming()
        let siren = makeRig { $0.responseMode = .siren; $0.jammingResponse = false }
        siren.engine.outputVolumeForTesting = { 0.1 }
        siren.engine.beginArming()
        XCTAssertTrue(siren.engine.sirenVolumeLow, "Siren mode, as before")
        siren.engine.cancelArming()
    }

    // MARK: - Free storage

    /// The ARM tap reads the free storage, and under 1 GB the list warns. Red: nothing reads it.
    func testTheArmReadsTheFreeStorageForTheList() {
        let rig = makeRig()
        rig.engine.freeStorageForTesting = { 400_000_000 }
        rig.engine.beginArming()
        XCTAssertEqual(rig.engine.freeStorageBytes, 400_000_000, "read at the ARM tap")
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmCheck.lowStorageLine))
        rig.engine.cancelArming()
    }

    // MARK: - "Arm anyway" (the owner, 2026-11-17)

    /// Start countdown asks again while the event log can't be saved, and the countdown waits for the answer.
    /// Red: the countdown starts at once.
    func testStartCountdownAsksArmAnywayWhileTheEventLogCannotBeSaved() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        rig.engine.beginArming()
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck)
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked again")
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "no countdown before the answer")
        rig.engine.cancelArming()
    }

    /// "Arm anyway" starts the countdown, and closes the question. Red: nothing asks, so the first check fails.
    func testArmAnywayStartsTheCountdown() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked again")
        rig.engine.armAnyway()
        XCTAssertFalse(rig.engine.armAnywayAsked, "answered")
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        rig.engine.cancelArming()
    }

    /// Cancel leaves the arm on its first screen, and Start countdown asks again: only "Arm anyway" goes on.
    /// Red: nothing asks.
    func testCancelLeavesTheArmOnItsFirstScreen() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked again")
        rig.engine.armAnywayAsked = false   // the dialog's Cancel, through its binding
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "still on the first screen")
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked again at the next tap")
        rig.engine.cancelArming()
    }

    /// "Arm anyway" answers for one arm: the next arm asks again. Red: nothing asks.
    func testArmAnywayAnswersForOneArmOnly() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        rig.engine.armAnyway()
        XCTAssertEqual(rig.engine.state, .arming, "this arm's countdown")
        rig.engine.cancelArming()
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "the next arm asks again")
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck)
        rig.engine.cancelArming()
    }

    /// A new arm starts with no question up, though the arm before ended with it up. Red: nothing asks.
    func testANewArmStartsWithNoQuestionUp() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked")
        rig.engine.cancelArming()   // the arm ends with the question up
        rig.engine.beginArming()
        XCTAssertFalse(rig.engine.armAnywayAsked, "a new arm starts with no question up")
        rig.engine.cancelArming()
    }

    /// Guard: with an event log that saves, Start countdown asks nothing.
    func testWithAWorkingEventLogStartCountdownAsksNothing() {
        let rig = makeRig()
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertFalse(rig.engine.armAnywayAsked)
        XCTAssertEqual(rig.engine.state, .arming, "the countdown at once")
        rig.engine.cancelArming()
    }

    /// Guard: the automatic re-arm after a crash never waits for "Arm anyway": no one is there to answer, and
    /// re-protecting beats waiting (F-12). It never comes to Start countdown.
    func testTheAutomaticReArmNeverWaitsForArmAnyway() async throws {
        UserDefaults.standard.set(true, forKey: "com.malinois.recovery.pendingReArm")
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.responseMode = .alert
        settings.enabledSensors = [.touch, .motion]
        let store = EventStore()
        try await makeTheLogFail(store)
        let engine = TestIsolation.trackHeld(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                              camera: FakeCamera(),
                                                              timing: EngineCharacterizationTests.fastTiming,
                                                              thermalState: { .nominal }))
        engine.letTheStartsStepGoForTesting()
        let counting = await waitUntil(timeout: 5) { engine.state == .arming }
        XCTAssertTrue(counting, "the owed re-arm counts down")
        XCTAssertTrue(engine.armWasAutoRecovered)
        XCTAssertFalse(engine.armAnywayAsked, "nothing waits for a tap")
        engine.disarm()
    }

    // MARK: - An iCloud refusal (item 255's M4; item 252's mythos-A4)

    /// iCloud's answer that its storage is full is read from the refusal, a partial failure's too.
    /// Red: no failure is read for it.
    func testAFullICloudIsReadFromTheRefusal() {
        XCTAssertTrue(CloudExfiltrator.failureIsQuota(CKError(.quotaExceeded)))
        let partial = CKError(.partialFailure,
                              userInfo: [CKPartialErrorsByItemIDKey: [CKRecord.ID(recordName: "meta"): CKError(.quotaExceeded)]])
        XCTAssertTrue(CloudExfiltrator.failureIsQuota(partial))
        XCTAssertFalse(CloudExfiltrator.failureIsQuota(CKError(.networkFailure)))
        XCTAssertFalse(CloudExfiltrator.failureIsQuota(CKError(.notAuthenticated)))
        XCTAssertFalse(CloudExfiltrator.failureIsQuota(URLError(.notConnectedToInternet)))
    }

    /// An upload iCloud refuses for a full iCloud, through the engine's upload, is surfaced as such, and the ARM tap
    /// keeps it for the arm check. Red: the reason is not read, and the arm clears the refusal.
    func testAFullICloudsRefusalIsNamedAndOutlastsTheArm() async throws {
        let (rig, cloud, enrollment, _) = try await makeVerifiedRig()
        cloud.saveAttemptForTesting = { _ in throw CKError(.quotaExceeded) }
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        enrollment.registerLocalEvent(event)
        rig.store.add(event)
        await rig.engine.exfiltrate(event)
        XCTAssertTrue(rig.engine.cloudPushRefused, "iCloud's refusal is surfaced")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "as a full iCloud")
        rig.engine.beginArming()
        XCTAssertTrue(rig.engine.cloudPushRefused, "the ARM tap keeps it, for the list")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota)
        XCTAssertTrue(rig.engine.armCheckInput.uploadRefused && rig.engine.armCheckInput.refusedForQuota)
        rig.engine.cancelArming()
    }

    /// Guard: an upload that goes through clears the refusal and its reason.
    func testAnUploadThatGoesThroughClearsTheRefusal() async throws {
        let (rig, cloud, enrollment, _) = try await makeVerifiedRig()
        cloud.saveAttemptForTesting = { _ in throw CKError(.quotaExceeded) }
        let refused = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        enrollment.registerLocalEvent(refused)
        rig.store.add(refused)
        await rig.engine.exfiltrate(refused)
        XCTAssertTrue(rig.engine.cloudPushRefused, "refused first")
        cloud.saveAttemptForTesting = { _ in }
        let landed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        enrollment.registerLocalEvent(landed)
        rig.store.add(landed)
        await rig.engine.exfiltrate(landed)
        XCTAssertFalse(rig.engine.cloudPushRefused, "an upload went through")
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "and its reason with it")
    }

    /// Home names a full iCloud plainly (N7) and keeps its words for any other refusal. Red: one line for every refusal.
    func testHomeNamesAFullICloudPlainly() {
        XCTAssertEqual(HomeView.uploadRefusedLine(quota: true), ArmCheck.iCloudFullLine)
        XCTAssertEqual(HomeView.uploadRefusedLine(quota: false), HomeView.uploadRefusedNotice)
    }

    /// Home shows the refusal only while an upload can still go through: with backup on. With backup off
    /// nothing retries it, and since it outlasts the arm it would stay for good. Red: whenever it is set.
    func testHomeShowsARefusalOnlyWhileAnUploadCanStillGoThrough() {
        XCTAssertTrue(HomeView.showsUploadRefused(refused: true, backupOn: true))
        XCTAssertFalse(HomeView.showsUploadRefused(refused: true, backupOn: false))
        XCTAssertFalse(HomeView.showsUploadRefused(refused: false, backupOn: true))
    }

    /// Home, as laid out, names a full iCloud plainly while an upload can still go through, and leaves the refusal out
    /// once backup is off, when nothing retries it. Red: one line for every refusal, shown whatever the switch.
    func testHomeNamesAFullICloudAndLeavesOutARefusalNothingRetries() async throws {
        let (rig, cloud, enrollment, _) = try await makeVerifiedRig()
        cloud.saveAttemptForTesting = { _ in throw CKError(.quotaExceeded) }
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        enrollment.registerLocalEvent(event)
        rig.store.add(event)
        await rig.engine.exfiltrate(event)
        let home = try layOut(HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(cloud)
            .environmentObject(rig.store))
        defer { home.close() }
        let named = await waitUntil(timeout: 5) { home.recorder.shown.contains(ArmCheck.iCloudFullLine) }
        XCTAssertTrue(named, "Home names a full iCloud: \(home.recorder.shown)")
        XCTAssertTrue(rig.engine.setCloudBackup(false))
        let leftOut = await waitUntil(timeout: 5) { !home.recorder.shown.contains(ArmCheck.iCloudFullLine) }
        XCTAssertTrue(leftOut, "with backup off nothing retries it: \(home.recorder.shown)")
    }

    // MARK: - The alert setup (item 253's N2)

    /// An arm whose alert setup fails puts the line on the list once the setup has answered. Red: no list.
    func testTheArmsFailedAlertSetupReachesTheList() async throws {
        let (rig, _, _, calls) = try await makeVerifiedRig()
        calls.savesFail = true
        rig.engine.beginArming()
        let ended = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(ended, "the arm's setup ran")
        let owed = await waitUntil(timeout: 2) { rig.engine.alertSetupOwed }
        XCTAssertTrue(owed, "the setup is owed")
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmCheck.alertSetupOwedLine), "and the list says so")
        rig.engine.cancelArming()
    }

    // MARK: - Home's notification line (item 253's N3; choice 3 (a))

    /// On a device that receives alerts, Home says when Time Sensitive is off, when Malinois's notifications go to the
    /// Scheduled Summary, and when their sounds are off (N13), in that order; nothing with the alerts switch off. Red:
    /// none of the three is read.
    func testHomeSaysWhatKeepsAReceivedAlertBack() {
        func notice(ts: Bool = false, summary: Bool = false, sounds: Bool = false, alerts: Bool = true) -> String? {
            MonitoringEngine.notificationNotice(authDenied: false, registrationFailed: false, notifyOtherDevices: alerts,
                                                timeSensitiveOff: ts, scheduledSummary: summary, soundsOff: sounds)
        }
        XCTAssertEqual(notice(ts: true), MonitoringEngine.timeSensitiveOffLine)
        XCTAssertEqual(notice(summary: true), MonitoringEngine.scheduledSummaryLine)
        XCTAssertEqual(notice(sounds: true), MonitoringEngine.soundsOffLine)
        XCTAssertEqual(notice(ts: true, summary: true, sounds: true),
                       [MonitoringEngine.timeSensitiveOffLine, MonitoringEngine.scheduledSummaryLine,
                        MonitoringEngine.soundsOffLine].joined(separator: " "))
        XCTAssertNil(notice())
        XCTAssertNil(notice(ts: true, alerts: false))
    }

    /// Notifications refused, or the push registration failed, are said alone. Red for the second: the developer's words.
    func testARefusalOrAFailedRegistrationIsSaidAlone() {
        let denied = MonitoringEngine.notificationNotice(authDenied: true, registrationFailed: false, notifyOtherDevices: true,
                                                         timeSensitiveOff: true, scheduledSummary: true)
        XCTAssertEqual(denied, "Notifications are off for Malinois - tamper alerts from your other devices won't be shown on this device. Allow Notifications in iOS Settings.")
        let unregistered = MonitoringEngine.notificationNotice(authDenied: false, registrationFailed: true,
                                                               notifyOtherDevices: true, soundsOff: true)
        XCTAssertEqual(unregistered, "This device can't receive alerts from your other devices right now. Close Malinois and open it "
                       + "again to retry.")   // in the owner's words of 2026-12-22 (A11)
    }

    // MARK: - The screens

    private func arming(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports (item 122's pattern).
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
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// The first arming screen shows the list between "How to disarm" and Start countdown, with every line the engine
    /// reads. Red: no list.
    func testTheFirstArmingScreenShowsTheListBetweenHowToDisarmAndStartCountdown() async throws {
        // Backup, the alarm and Camera off: the same lines whatever the Simulator's iCloud says.
        let rig = makeRig { $0.cloudBackup = false; $0.jammingResponse = false; $0.enabledSensors.remove(.camera) }
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let laidOut = await waitUntil(timeout: 5) {
            [ArmCheck.heading, ArmCheck.cameraOffLine, MonitoringEngine.backupOffNotice, DisarmTip.holdHeadline, "Start countdown"]
                .allSatisfy { screen.recorder.frames[$0] != nil }
        }
        XCTAssertTrue(laidOut, "the list is on the first arming screen: \(screen.recorder.shown)")
        let heading = try XCTUnwrap(screen.recorder.frames[ArmCheck.heading])
        let disarm = try XCTUnwrap(screen.recorder.frames[DisarmTip.holdHeadline])
        let start = try XCTUnwrap(screen.recorder.frames["Start countdown"])
        XCTAssertGreaterThan(heading.minY, disarm.maxY, "below How to disarm")
        XCTAssertLessThan(heading.maxY, start.minY, "above Start countdown")
        let everyLine = await waitUntil(timeout: 5) {
            ArmCheck.lines(rig.engine.armCheckInput).allSatisfy { screen.recorder.shown.contains($0.text) }
        }
        XCTAssertTrue(everyLine, "every line the engine reads is on screen: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "a line, so not \"Nothing to fix.\"")
        rig.engine.cancelArming()
    }

    /// With nothing to warn about, the list says "Nothing to fix.". Red: no list. Nothing to warn about includes Guided
    /// Access on: since 1.16 an arm with it off is warned about whatever the requirement (BACKLOG 276's mythos-17).
    func testTheFirstArmingScreenSaysNothingToFixWhenNothingIsWrong() async throws {
        let (rig, _, _, calls) = try await makeVerifiedRig { $0.responseMode = .siren }
        rig.engine.freeStorageForTesting = { 50_000_000_000 }
        rig.engine.simulateGuidedAccessForTesting(on: true)
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let setUp = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(setUp, "the arm's alert setup answered")
        // This rig has Camera off, which 1.17 says in grey, no warning (BACKLOG 290, the second round).
        XCTAssertEqual(texts(rig.engine.armCheckInput), ["Camera is off, so no photo or clip will be captured."],
                       "nothing to warn about on this phone")
        let said = await waitUntil(timeout: 5) { screen.recorder.shown.contains(ArmCheck.nothingToFix) }
        XCTAssertTrue(said, "\"Nothing to fix.\": \(screen.recorder.shown)")
        rig.engine.cancelArming()
    }

    /// While the event log can't be saved, the screen shows its red line, Start countdown asks "Arm anyway" in a dialog,
    /// and that answer starts the countdown. Red: no line, and no question. The button itself is pressed: wired past the question,
    /// it would arm a phone that keeps no record, and the owner would not hear of it (BACKLOG 290, the audit's 159).
    func testTheArmingScreenAsksArmAnywayAndItsAnswerStartsTheCountdown() async throws {
        let rig = makeRig()
        try await makeTheLogFail(rig.store)
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let redLine = await waitUntil(timeout: 5) { screen.recorder.shown.contains(HomeView.logNotice) }
        XCTAssertTrue(redLine, "the log's red line is on the list: \(screen.recorder.shown)")
        let ready = await waitUntil(timeout: 5) { screen.recorder.actions[ArmingView.startCountdown] != nil }
        XCTAssertTrue(ready, "Start countdown can be pressed - a control: \(screen.recorder.shown)")
        screen.recorder.actions[ArmingView.startCountdown]?()
        let asked = await waitUntil(timeout: 5) { screen.recorder.shown.contains(ArmCheck.armAnywayTitle) }
        XCTAssertTrue(asked, "Start countdown asks again: \(screen.recorder.shown)")
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "no countdown before the answer")
        let armAnyway = try XCTUnwrap(screen.recorder.actions[ArmCheck.armAnywayButton], "the dialog offers Arm anyway")
        armAnyway()
        let counting = await waitUntil(timeout: 5) { rig.engine.state == .arming }
        XCTAssertTrue(counting, "Arm anyway starts the countdown")
        rig.engine.cancelArming()
    }

    /// The countdown repeats the list's lines, without its heading. Red: no list.
    func testTheCountdownRepeatsTheList() async throws {
        let rig = makeRig { $0.cloudBackup = false; $0.jammingResponse = false; $0.enabledSensors.remove(.camera) }
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let repeated = await waitUntil(timeout: 5) {
            rig.engine.state == .arming && screen.recorder.shown.contains(DisarmTip.countdownReminder)
                && !screen.recorder.shown.contains(ArmCheck.heading) && screen.recorder.shown.contains(ArmCheck.cameraOffLine)
        }
        XCTAssertTrue(repeated, "the countdown repeats the list's lines: \(screen.recorder.shown)")
        rig.engine.cancelArming()
    }
}
