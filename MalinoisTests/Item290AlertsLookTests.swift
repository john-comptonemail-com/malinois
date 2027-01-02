//
//  Item290AlertsLookTests.swift
//  MalinoisTests
//
//  1.18, row 26: another device on the account turns the alerts off, or makes them say nothing, and this iPhone's own switch goes on saying "on".
//  Malinois asks iCloud now and then, says it on Home, in Settings and once in the Event Log, and leaves the alerts as they are (ADR 0135). Off
//  counts only after two whole answers. The account: `ICloudStandIn`. The clock that the pauses are measured by is the test's.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290AlertsLookTests: XCTestCase {

    private typealias Rig = Item265Rig
    private static let tamper = CloudExfiltrator.makeTamperSubscription(), disarm = CloudExfiltrator.makeDisarmSubscription()
    private static let entries = ["iCloudAlertsOff", "iCloudAlertsPartlyOff"]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290AlertsLook")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The clock that no setting moves, as the test sets it.
    @MainActor private final class Clock {
        var now = ContinuousClock.now
        func goOn(_ minutes: Double) { now += .seconds(minutes * 60) }
    }

    /// A verified phone whose iCloud is `icloud`, disarmed, its alerts all set up a while ago unless `setUp` is false.
    private func phone(_ icloud: ICloudStandIn, _ clock: Clock, setUp: Bool = true) async throws -> Item265Phone {
        let phone = try await Rig.phone { $0.gracePeriodSeconds = 0 }
        icloud.serve(phone.cloud)
        await Rig.launchReadIsOver(phone)
        phone.engine.lapseClockForTesting = { clock.now }
        phone.engine.cloudCoordinator.alertsLookAgainAfter = .milliseconds(60)
        guard setUp else { return phone }
        phone.engine.refreshAlertSetup()
        let done = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 }
        XCTAssertTrue(done, "both alerts are set up - a control")
        try await Task.sleep(for: .milliseconds(100))
        clock.goOn(60)
        return phone
    }

    /// `alert` under its own name, changed as `change` says.
    private func changed(_ alert: CKQuerySubscription, recordType: String? = nil, _ change: (CKSubscription.NotificationInfo) -> Void = { _ in })
        -> CKQuerySubscription {
        let new = CKQuerySubscription(recordType: recordType ?? alert.recordType ?? "", predicate: alert.predicate,
                                      subscriptionID: alert.subscriptionID, options: alert.querySubscriptionOptions)
        let info = CKSubscription.NotificationInfo()
        info.title = alert.notificationInfo?.title
        info.alertBody = alert.notificationInfo?.alertBody
        info.soundName = alert.notificationInfo?.soundName
        info.shouldSendMutableContent = true
        info.shouldSendContentAvailable = true
        change(info)
        new.notificationInfo = info
        return new
    }

    private func home(_ phone: Item265Phone) -> some View {
        HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud).environmentObject(phone.store)
    }

    /// Whether Malinois is in front, as the test says and Home reads it.
    private final class Front: ObservableObject { @Published var phase = ScenePhase.active { didSet { IOSNotices.send(phase, after: oldValue) } } }

    private struct InFront<Content: View>: View {
        @ObservedObject var front: Front
        let content: Content
        var body: some View { content.environment(\.scenePhase, front.phase) }
    }

    private func questions(_ icloud: ICloudStandIn) -> Int { icloud.asked.filter { $0 is CKFetchSubscriptionsOperation }.count }

    /// The log's entries that say so, the oldest first, each with whether it names an armed session.
    private func said(_ phone: Item265Phone) -> [String] {
        phone.store.events.reversed().filter { Self.entries.contains($0.stateChange ?? "") }
            .map { "\($0.stateChange ?? "")\($0.armedSession == Event.noArmedSession ? "" : ", armed")" }
    }

    /// Settings' iCloud row, and what its page says at its top.
    private func settings(_ phone: Item265Phone) -> (row: String, page: [String]) {
        let facts = SettingsFacts(settings: phone.settings, engine: phone.engine, readings: SettingsReadings(), cloud: phone.cloud,
                                  enrollment: phone.enrollment)
        return (facts.iCloudRow.words, facts.iCloudFaults.compactMap(\.sentence))
    }

    // MARK: - What is said

    /// The owner turned the alerts off on an iPad because it buzzed, or somebody else did. They open Malinois on this iPhone, whose switch says on:
    /// Home says that the alerts are off, Settings says it on its iCloud row and page, and the Event Log keeps it. Red: nothing said so, and the
    /// silence read as a quiet day.
    func testAlertsTurnedOffElsewhereAreSaidOnHomeInSettingsAndInTheLog() async throws {
        let cases: [(String, [CKSubscription], Bool)] = [
            ("both are gone", [], false),
            ("one is gone", [Self.tamper], true),
            ("one is set off by other records", [changed(Self.tamper, recordType: CloudExfiltrator.beatRecordTypeV2), Self.disarm], true),
            ("neither has words", [changed(Self.tamper) { $0.alertBody = nil }, changed(Self.disarm) { $0.alertBody = nil }], false),
        ]
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = root }
        for (number, (what, left, some)) in cases.enumerated() {
            EventStore.rootOverrideForTesting = root.appendingPathComponent("case-\(number)", isDirectory: true)   // a log of its own
            let icloud = ICloudStandIn(), clock = Clock()
            let phone = try await phone(icloud, clock)
            icloud.alerts = left
            let words = HomeNotice.alertsOff(some: some).words
            _ = try await shownOnScreen(home(phone).environment(\.scenePhase, .active), until: { $0.contains(words) })
            XCTAssertEqual(settings(phone).row, "Alerts not set up", what)
            XCTAssertTrue(settings(phone).page.contains(words), "\(what): \(settings(phone).page)")
            XCTAssertEqual(said(phone), [some ? "iCloudAlertsPartlyOff" : "iCloudAlertsOff"], what)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(icloud.alerts.map(\.subscriptionID), left.map(\.subscriptionID), "\(what): and they are left as they are")
        }
    }

    /// Armed, with the alerts turned off elsewhere: the five-minute check finds it and writes it down, once, however long it goes on, and never turns
    /// them on again. The owner may have turned them off to stop one alert after another. Red: no entry.
    func testAnArmedPhoneNotesItOnceAndLeavesTheAlertsOff() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        await Rig.waitUntil(timeout: 5) { phone.engine.armICloudChecks?.out != true }
        icloud.alerts = []
        let before = questions(icloud)
        for _ in 0..<12 {
            clock.goOn(5)
            phone.engine.runArmedCheck()
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(said(phone), ["iCloudAlertsOff, armed"], "one entry of this armed session")
        XCTAssertEqual(icloud.alerts, [], "and the alerts are as they were left")
        XCTAssertEqual(questions(icloud) - before, 8, "asked every 15 minutes, twice each time")
        phone.engine.disarm()
    }

    /// The alerts were turned off elsewhere, and nobody looked at Home. The next ARM, and while armed the network's return, put them back, as they
    /// always did; now the Event Log says that they had been off, before they are back. Red: they were put back without a word.
    func testASetupThatPutsThemBackSaysSoFirst() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        var saidAtTheSave: [Int] = []
        icloud.answer = { operation in
            if (operation as? CKModifySubscriptionsOperation)?.subscriptionsToSave?.isEmpty == false { saidAtTheSave.append(self.said(phone).count) }
            return .does
        }
        icloud.alerts = []
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        let back = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 }
        XCTAssertTrue(back, "the arm puts them back - a control")
        XCTAssertEqual(said(phone), ["iCloudAlertsOff"], "of no armed session: it was found as the arm began")
        await Rig.waitUntil(timeout: 5) { phone.engine.armICloudChecks?.out != true }
        icloud.alerts = [Self.tamper]
        clock.goOn(2)
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        let again = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 }
        XCTAssertTrue(again, "the network's return puts it back - a control")
        XCTAssertEqual(said(phone), ["iCloudAlertsOff", "iCloudAlertsPartlyOff, armed"], "and one entry of the armed session")
        XCTAssertEqual(saidAtTheSave, [1, 1, 2], "each said before it was put back")
        phone.engine.disarm()
    }

    /// The setup finds the alerts gone, and its second question has no answer. It puts them back all the same, since other devices have to be alerted, and says
    /// that they had been off: nobody would learn it otherwise.
    func testASetupThatGetsNoSecondAnswerSaysSoToo() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        icloud.alerts = []
        var asked = 0
        icloud.answer = { operation in
            guard operation is CKFetchSubscriptionsOperation else { return .does }
            asked += 1
            return asked == 2 ? .fails(.networkFailure) : .does
        }
        phone.engine.refreshAlertSetup()
        let back = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 }
        XCTAssertTrue(back, "they are put back")
        XCTAssertEqual(asked, 2, "a control")
        XCTAssertEqual(said(phone), ["iCloudAlertsOff"])
    }

    /// Another device changes the alerts between a setup's two questions. The setup goes by what it heard last: it puts back what is gone then, and leaves
    /// what is there again as it is. Red: it went by the first list, left an alert missing that the log had just called off, and said that all was set up.
    func testASetupGoesByItsNewestList() async throws {
        let cases: [(String, [CKSubscription], [CKSubscription], [String])] = [
            ("one more is taken", [Self.tamper], [], ["iCloudAlertsOff"]), ("they are put back", [], [Self.tamper, Self.disarm], []),
        ]
        for (what, first, second, entry) in cases {
            let icloud = ICloudStandIn(), clock = Clock()
            let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
            defer { EventStore.rootOverrideForTesting = root }
            EventStore.rootOverrideForTesting = root.appendingPathComponent(entry.isEmpty ? "back" : "taken", isDirectory: true)   // a log of its own
            let phone = try await phone(icloud, clock)
            icloud.alerts = first
            let asked = questions(icloud), changes = icloud.alertChanges.count
            icloud.answer = { operation in
                if operation is CKFetchSubscriptionsOperation, self.questions(icloud) == asked + 2 { icloud.alerts = second }
                return .does
            }
            let setup = phone.engine.refreshAlertSetup()
            await setup?.value
            XCTAssertEqual(questions(icloud), asked + 2, "\(what): asked twice - a control")
            XCTAssertEqual(Set(icloud.alerts.map(\.subscriptionID)), [Self.tamper.subscriptionID, Self.disarm.subscriptionID], "\(what): both are there")
            XCTAssertEqual(icloud.alertChanges.count - changes, 2 - second.count, "\(what): what the setup saved")
            XCTAssertEqual(said(phone), entry, "\(what): the log")
        }
    }

    /// A setup of this iPhone's has failed and is still owed, and then another device turns the alerts off. Somebody looks at Home: the setup that is owed
    /// is done, and the log says first that they were off. Red: Home's look did nothing at all, and pulling down used up its minute.
    func testWhileASetupIsOwedHomesLookDoesIt() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .fails(.networkFailure) : .does }
        await phone.engine.refreshAlertSetup()?.value
        XCTAssertTrue(phone.engine.alertSetupOwed, "it is owed - a control")
        icloud.answer = { _ in .does }
        icloud.alerts = []
        clock.goOn(2)
        phone.engine.lookAtTheAlerts(.pulledDown)
        let done = await Rig.waitUntil(timeout: 5) { !phone.engine.alertSetupOwed }
        XCTAssertTrue(done, "the look does what is owed")
        XCTAssertEqual(icloud.alerts.count, 2, "both alerts are there again")
        XCTAssertEqual(said(phone), ["iCloudAlertsOff"], "and the log says that they were off")
    }

    /// Somebody verifies iCloud access, which sets the alerts up, and arms half a minute later. iCloud's list lags behind and hasn't got them yet: the
    /// arm's setup saves them once more, and accuses nobody. Later on the same list is another device's doing. Red: the Event Log said that another device
    /// may have turned them off.
    func testASetupRightAfterOneAccusesNobody() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock, setUp: false)
        func setUp() async throws {
            icloud.alerts = []   // the list, as it is given
            phone.engine.refreshAlertSetup()
            let done = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 && phone.enrollment.alertsWereSetUp }
            XCTAssertTrue(done, "both alerts are saved - a control")
            try await Task.sleep(for: .milliseconds(100))
        }
        try await setUp()
        clock.goOn(0.5)
        try await setUp()
        XCTAssertEqual(said(phone), [], "half a minute after the first")
        clock.goOn(1.1)
        try await setUp()
        XCTAssertEqual(said(phone), ["iCloudAlertsOff"], "more than a minute after the second")
    }

    /// An alert without words shows nothing on the other devices, and one without a sound is heard by nobody. The next setup puts both right. A later
    /// version's words, or its key in their place, are left alone. Red: both stayed.
    func testASetupPutsRightAnAlertWithoutWordsOrSound() {
        func toSave(_ alert: CKQuerySubscription) -> [String] {
            CloudExfiltrator.subscriptionsToSave(existing: CloudExfiltrator.storedSubscriptions([alert, Self.disarm])).map(\.subscriptionID)
        }
        XCTAssertEqual(toSave(changed(Self.tamper) { $0.alertBody = nil }), [Self.tamper.subscriptionID], "no words")
        XCTAssertEqual(toSave(changed(Self.tamper) { $0.soundName = nil }), [Self.tamper.subscriptionID], "no sound")
        XCTAssertEqual(toSave(changed(Self.tamper) { $0.alertBody = "A later version's words." }), [], "other words")
        XCTAssertEqual(toSave(changed(Self.tamper) { $0.alertBody = nil; $0.alertLocalizationKey = "TAMPER" }), [], "a key")
        XCTAssertEqual(toSave(Self.tamper), [], "a control: as it is")
    }

    // MARK: - When nothing is said

    /// What could make a false alarm of it, one by one. In each iCloud's list lacks the alerts, or seems to, and nothing is said on Home, in Settings or in
    /// the log.
    func testNothingIsSaidWhereItIsNotSure() async throws {
        typealias Facts = (phone: Item265Phone, icloud: ICloudStandIn, clock: Clock)
        /// Before the look, and once iCloud was asked the first time.
        let cases: [(String, (Facts) -> Void, (Facts) -> Void)] = [
            ("they are back at the second look", { _ in }, { $0.icloud.alerts = [Self.tamper, Self.disarm] }),
            ("iCloud gives no answer", { $0.icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .fails(.networkFailure) : .does } }, { _ in }),
            ("the second question has none", { _ in }, { $0.icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .fails(.requestRateLimited) : .does } }),
            ("the list comes in part", {
                $0.icloud.alerts = [Self.tamper, Self.disarm]
                $0.icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .refusesEach(.internalError) : .does }
            }, { _ in }),
            ("another account meanwhile", { _ in }, { $0.phone.cloud.accountIdentityForTesting = { "account-b" } }),
            ("the switch turned off here meanwhile", { _ in }, { $0.phone.settings.notifyOtherDevices = false }),
            ("a setup begun meanwhile", { _ in }, { _ = $0.phone.engine.beginAlertSetup() }),
            ("backup off", { $0.phone.settings.cloudBackup = false }, { _ in }),
            ("the switch off", { $0.phone.settings.notifyOtherDevices = false }, { _ in }),
            ("iOS says that the account needs attention", { $0.phone.cloud.applyAccountStatus(.temporarilyUnavailable) }, { _ in }),
            ("no network", { $0.phone.engine.simulateConnectivityForTesting(online: false) }, { _ in }),
            ("a setup less than a minute ago", { facts in
                _ = facts.phone.engine.beginAlertSetup()
                facts.clock.goOn(0.9)
            }, { _ in }),
        ]
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = root }
        for (number, (what, before, between)) in cases.enumerated() {
            EventStore.rootOverrideForTesting = root.appendingPathComponent("case-\(number)", isDirectory: true)   // a log of its own
            let icloud = ICloudStandIn(), clock = Clock()
            let phone = try await phone(icloud, clock)
            icloud.alerts = []
            before((phone, icloud, clock))
            let asked = questions(icloud)
            var firstAnswered = false
            let answer = icloud.answer
            icloud.answer = { operation in
                if operation is CKFetchSubscriptionsOperation, !firstAnswered {
                    firstAnswered = true
                    Task { between((phone, icloud, clock)) }   // once this answer is in
                }
                return answer(operation)
            }
            phone.engine.lookAtTheAlerts(.homeCameUp)
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertNil(phone.engine.alertsFoundOff, what)
            XCTAssertEqual(said(phone), [], what)
            XCTAssertLessThanOrEqual(questions(icloud) - asked, 2, "\(what): two questions at most")
        }
    }

    /// Other words, no sound, and one that Malinois can't adjust as it arrives: all three alert, so none of them is "off". A later version may have words of
    /// its own.
    func testWhatStillAlertsIsNotOff() {
        for (what, alert) in [("other words", changed(Self.tamper) { $0.alertBody = "Later words." }),
                              ("no sound", changed(Self.tamper) { $0.soundName = nil }),
                              ("a key for words", changed(Self.tamper) { $0.alertBody = nil; $0.alertLocalizationKey = "TAMPER" }),
                              ("not to be adjusted", changed(Self.tamper) { $0.shouldSendMutableContent = false })] {
            XCTAssertEqual(CloudExfiltrator.alertsFound(in: CloudExfiltrator.storedSubscriptions([alert, Self.disarm])), .on, what)
        }
        // A filter that reads otherwise: a setup saves it again, and nobody is accused of it, since iCloud itself might give it back so.
        let filtered = CKQuerySubscription(recordType: Self.tamper.recordType ?? "", predicate: NSPredicate(value: false),
                                           subscriptionID: Self.tamper.subscriptionID, options: Self.tamper.querySubscriptionOptions)
        filtered.notificationInfo = Self.tamper.notificationInfo
        let stored = CloudExfiltrator.storedSubscriptions([filtered, Self.disarm])
        XCTAssertEqual(CloudExfiltrator.alertsFound(in: stored), .on, "another filter")
        XCTAssertEqual(CloudExfiltrator.subscriptionsToSave(existing: stored).map(\.subscriptionID), [Self.tamper.subscriptionID], "which a setup puts right")
        XCTAssertEqual(CloudExfiltrator.alertsFound(in: [:]), .off)
    }

    /// An iPhone that comes from 1.17, or whose first setup failed, has no note that the alerts were ever set up. The first look sets them up, and says
    /// nothing: nobody took anything away.
    func testWithoutTheNoteALookSetsThemUpAndSaysNothing() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock, setUp: false)
        phone.engine.lookAtTheAlerts(.homeCameUp)
        let done = await Rig.waitUntil(timeout: 5) { icloud.alerts.count == 2 }
        XCTAssertTrue(done, "both are set up")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(phone.engine.alertsFoundOff, "nothing on Home")
        XCTAssertEqual(said(phone), [], "and nothing in the log")
    }

    // MARK: - How often, and until when

    /// Home as it comes up asks at most every 15 minutes, somebody who pulls it down at once, at most once a minute.
    func testHowOftenICloudIsAsked() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        let before = questions(icloud)
        func asked(_ asker: MonitoringEngine.AlertsLookAsker) async throws -> Int {
            phone.engine.lookAtTheAlerts(asker)
            try await Task.sleep(for: .milliseconds(150))
            return questions(icloud) - before
        }
        var counts = [try await asked(.homeCameUp), try await asked(.homeCameUp), try await asked(.pulledDown)]
        clock.goOn(1.1)
        counts += [try await asked(.homeCameUp), try await asked(.pulledDown)]
        clock.goOn(14)
        counts.append(try await asked(.homeCameUp))
        clock.goOn(1.1)
        counts.append(try await asked(.homeCameUp))
        XCTAssertEqual(counts, [1, 1, 1, 1, 2, 2, 3], "both alerts are there: one question each time")
    }

    /// Each place from which Malinois asks does ask: Home as it comes up, Home pulled down, Settings' iCloud page, and Malinois coming back to the
    /// front. The other tests ask for the look themselves, so one of these calls could have gone without a test failing, and the line with it.
    func testEachPlaceThatAsksDoesAsk() async throws {
        let icloud = ICloudStandIn(), clock = Clock(), front = Front()
        let phone = try await phone(icloud, clock)
        phone.engine.cloudFetchForTesting = { _ in ([], true) }   // Home's pulls read nothing
        let before = questions(icloud)
        func hasAsked(_ times: Int, _ place: String) async {
            let done = await Rig.waitUntil(timeout: 5) {
                self.questions(icloud) - before == times && !phone.engine.cloudCoordinator.alertsLook.isRunning
            }
            XCTAssertTrue(done, "\(place): asked \(questions(icloud) - before) times, not \(times)")
            clock.goOn(1.1)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: InFront(front: front, content: home(phone)))
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        await hasAsked(1, "Home comes up")
        await phone.engine.refreshHome()
        await hasAsked(2, "Home is pulled down")
        phone.engine.iCloudPageOpened()
        await hasAsked(3, "Settings' iCloud page opens")
        clock.goOn(15)
        front.phase = .background
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(questions(icloud) - before, 3, "off the screen nothing asks - a control")
        front.phase = .active
        await hasAsked(4, "Malinois comes back to the front")
    }

    /// The line stays while iCloud gives no answer. It goes with a whole answer that finds both, with an ARM, a test alert or the switch that set them up
    /// again, with backup turned off here, and with another account.
    func testWhatTakesTheLineAway() async throws {
        let ends: [(String, (Item265Phone, ICloudStandIn, Clock) async -> Void)] = [
            ("a whole answer", { phone, icloud, clock in
                icloud.alerts = [Self.tamper, Self.disarm]
                clock.goOn(2)
                phone.engine.lookAtTheAlerts(.pulledDown)
            }),
            ("an ARM", { phone, _, _ in phone.engine.beginArming() }),
            ("a test alert", { phone, _, _ in await phone.engine.sendTestAlert() }),
            ("the switch turned off here", { phone, _, _ in phone.settings.notifyOtherDevices = false }),
            ("backup turned off here", { phone, _, _ in phone.engine.setCloudBackup(false) }),
            ("another account", { phone, _, _ in
                phone.cloud.accountIdentityForTesting = { "account-b" }
                _ = await phone.cloud.acquireCloudLease()
            }),
        ]
        for (what, end) in ends {
            let icloud = ICloudStandIn(), clock = Clock()
            let phone = try await phone(icloud, clock)
            icloud.alerts = []
            phone.engine.lookAtTheAlerts(.homeCameUp)
            let found = await Rig.waitUntil(timeout: 5) { phone.engine.alertsFoundOff == false }
            XCTAssertTrue(found, "\(what): said - a control")
            icloud.answer = { _ in .fails(.networkFailure) }
            clock.goOn(20)
            phone.engine.lookAtTheAlerts(.homeCameUp)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(phone.engine.alertsFoundOff, false, "\(what): it stays while iCloud gives no answer")
            icloud.answer = { _ in .does }
            await end(phone, icloud, clock)
            let gone = await Rig.waitUntil(timeout: 5) { phone.engine.alertsFoundOff == nil }
            XCTAssertTrue(gone, "\(what): it goes")
            phone.engine.cancelArming()
        }
    }

    /// Turned off elsewhere again and again: one entry until the next arm, one in that armed session, and one after it.
    func testTheLogSaysItOnceInAnArmedSessionAndOnceBetweenTwo() async throws {
        let icloud = ICloudStandIn(), clock = Clock()
        let phone = try await phone(icloud, clock)
        func find() async throws {
            icloud.alerts = []
            clock.goOn(20)
            phone.engine.lookAtTheAlerts(phone.engine.isUnderWay ? .armedCheck : .homeCameUp)
            try await Task.sleep(for: .milliseconds(250))
        }
        try await find()
        try await find()
        XCTAssertEqual(said(phone), ["iCloudAlertsOff"], "once between two sessions")
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        await Rig.waitUntil(timeout: 5) { phone.engine.armICloudChecks?.out != true }
        try await find()
        try await find()
        XCTAssertEqual(said(phone), ["iCloudAlertsOff", "iCloudAlertsOff, armed"], "once in the session")
        phone.engine.disarm()
        try await find()
        try await find()
        XCTAssertEqual(said(phone), ["iCloudAlertsOff", "iCloudAlertsOff, armed", "iCloudAlertsOff"], "and once after it")
    }
}
