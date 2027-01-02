//
//  Item57WatchRelayTests.swift
//  MalinoisTests
//
//  BACKLOG 57, build 60 (owner, 2026-10-12: "A, go ahead"; ADR 0043). TestFlight 1.6 (59) showed
//  iCloud never sends a watch the alerts caused by its own paired iPhone (the iPad mini's reached
//  it in about 2 s), so the armed iPhone also sends its own alerts straight to its watch over
//  Bluetooth or shared Wi-Fi. The relay watches the log: each new first-hand incident sends the
//  tamper alert and each new first-hand disarm the disarm alert, on the same terms as the iCloud
//  alerts (Cross-device alerts on, Pro active), with the iCloud alerts' fixed texts. Written before
//  the change, red at that commit (against compile-only stubs).
//

import WatchConnectivity
import XCTest
@testable import Malinois

@MainActor
final class Item57WatchRelayTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem57Relay")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func event(stateChange: String? = nil, from device: String? = nil,
                       sensors: [SensorType] = [.motion]) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: stateChange == nil ? sensors : [],
              stateChange: stateChange, sourceDevice: device)
    }

    // MARK: - Which events send which alert

    /// A first-hand incident sends the tamper alert and a first-hand disarm the disarm alert;
    /// another device's events and silent status entries send nothing.
    func testEachNewFirstHandIncidentAndDisarmSendsItsAlert() {
        let trip = event()
        let disarm = event(stateChange: "disarmed")
        let alerts = WatchAlertRelay.alerts(for: [trip, disarm, event(stateChange: "armed"),
                                                  event(stateChange: "thermalSerious"), event(from: "iPad mini"),
                                                  event(stateChange: "disarmed", from: "iPad mini")],
                                            alertsOn: true)
        XCTAssertEqual(alerts.map(\.kind), [.tamper, .disarm])
        XCTAssertEqual(alerts.map(\.eventID), [trip.id, disarm.id])
    }

    /// Only on the iCloud alerts' terms: Cross-device alerts on.
    func testNothingIsSentWithCrossDeviceAlertsOff() {
        XCTAssertTrue(WatchAlertRelay.alerts(for: [event()], alertsOn: false).isEmpty)
    }

    /// The relay watches the log: what was there when it started is not news, a new incident is sent
    /// once, and a later update to the same event (coalescing, sync) sends nothing more.
    func testTheRelaySendsEachNewEventOnce() {
        let store = EventStore()
        store.add(event())
        let settings = AppSettings(alarm: true)
        settings.notifyOtherDevices = true
        var sent: [WatchAlertMessage] = []
        let relay = WatchAlertRelay(store: store, settings: settings, send: { sent.append($0) })
        relay.start()
        XCTAssertTrue(sent.isEmpty, "the log at start is not news")
        let trip = event()
        store.add(trip)
        XCTAssertEqual(sent.map(\.eventID), [trip.id])
        store.add(event(from: "iPad mini"))
        XCTAssertEqual(sent.count, 1, "another device's event comes through iCloud instead")
        store.add(event(stateChange: "disarmed"))
        XCTAssertEqual(sent.map(\.kind), [.tamper, .disarm])
    }

    // MARK: - What waits for the stored settings

    /// What is logged before the owner's settings can be read waits for them, since only they say whether the alerts are on. At most 20
    /// wait, as in the watch link's own outbox, the newest kept; they go out once the settings load, and later ones at once.
    func testAtMostTwentyIncidentsWaitForTheSettings() throws {
        Item265SealedStore.begin()
        defer { Item265SealedStore.end() }
        let settings = try Item265SealedStore.sealedSettings()   // the owner's have the alerts on
        let store = EventStore()
        var sent: [WatchAlertMessage] = []
        let relay = WatchAlertRelay(store: store, settings: settings, send: { sent.append($0) })
        relay.start()
        let incidents = (0..<25).map { _ in event() }
        for incident in incidents { store.add(incident) }
        XCTAssertTrue(sent.isEmpty, "not before the settings load")
        Item265SealedStore.unseal(settings)
        XCTAssertTrue(Item265Rig.pump(until: { !settings.awaitingUnlock }, timeout: 3), "the settings load - a control")
        XCTAssertEqual(sent.map(\.eventID), incidents.suffix(20).map(\.id), "the newest 20")
        let trip = event()
        store.add(trip)
        XCTAssertEqual(sent.last?.eventID, trip.id, "and a later one at once")
        withExtendedLifetime(relay) {}
    }

    /// Only what can alert takes one of the twenty places: another device's copies, which a read of iCloud brings, and this phone's quiet
    /// entries alert nobody, and push nothing out. The switch is still asked as the settings load, and an interruption still has the time it
    /// is sent, or the watch would sum it up as an alert of long ago. Red: twenty of them, and the interruption's alert was gone.
    func testWhatAlertsNobodyTakesNoPlaceWhileTheSettingsAreAwaited() throws {
        for alertsOn in [true, false] {
            Item265SealedStore.begin()
            defer { Item265SealedStore.end() }
            let settings = try Item265SealedStore.sealedSettings(alertsOn: alertsOn)
            let store = EventStore()
            var sent: [WatchAlertMessage] = []
            let relay = WatchAlertRelay(store: store, settings: settings, send: { sent.append($0) })
            relay.start()
            let hourAgo = Date().addingTimeInterval(-3_600)
            let stop = store.add(Event(startDate: hourAgo, endDate: hourAgo, triggeredSensors: [], interrupted: true))
            store.mergeFromCloud((0..<WatchLinkOutbox.limit).map { _ in event(from: "iPad mini") })
            for _ in 0..<WatchLinkOutbox.limit { store.add(event(stateChange: "thermalSerious")) }
            XCTAssertTrue(sent.isEmpty, "not before the settings load")
            Item265Rig.pump(until: { false }, timeout: 0.1)
            let loading = Date()
            Item265SealedStore.unseal(settings)
            XCTAssertTrue(Item265Rig.pump(until: { !settings.awaitingUnlock }, timeout: 3), "the settings load - a control")
            XCTAssertEqual(settings.notifyOtherDevices, alertsOn, "the owner's switch - a control")
            XCTAssertEqual(sent.map(\.eventID), alertsOn ? [stop.id] : [], "the interruption's alone, where the alerts are on: \(alertsOn)")
            if let message = sent.first { XCTAssertGreaterThanOrEqual(message.at, loading, "with the time it is sent") }
            withExtendedLifetime(relay) {}
        }
    }

    // MARK: - The message

    /// The watch shows the iCloud alerts' own fixed texts: no device, sensor or evidence detail.
    func testTheMessageCarriesTheICloudAlertsFixedTexts() {
        let tamper = WatchAlertMessage(kind: .tamper, eventID: UUID(), at: Date())
        let disarm = WatchAlertMessage(kind: .disarm, eventID: UUID(), at: Date())
        XCTAssertEqual(tamper.title, "Malinois")
        XCTAssertEqual(tamper.body, CloudExfiltrator.makeTamperSubscription().notificationInfo?.alertBody)
        XCTAssertEqual(disarm.body, CloudExfiltrator.makeDisarmSubscription().notificationInfo?.alertBody)
        XCTAssertNotEqual(tamper.notificationIdentifier, disarm.notificationIdentifier, "one alert per event")
    }

    /// The message survives the trip to the watch, and anything else is ignored.
    func testTheMessageRoundTripsAndRejectsAnythingElse() {
        let message = WatchAlertMessage(kind: .disarm, eventID: UUID(), at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(WatchAlertMessage(userInfo: message.userInfo), message)
        XCTAssertNil(WatchAlertMessage(userInfo: [:]))
        XCTAssertNil(WatchAlertMessage(userInfo: ["kind": "tamper", "id": "not a UUID", "at": 1.0]))
    }

    /// The app starts the relay with its services, before the engine, so a record the engine writes
    /// at launch is relayed too: here the interruption record of an armed session the app never
    /// ended. Run through the launch's own construction; read from the app's source, this passed
    /// with the relay built but never started (the test-suite audit's probe W340; P4).
    func testTheAppStartsTheRelayBeforeTheEngine() throws {
        UserDefaults.standard.set(0.5, forKey: "com.malinois.armedSession.brightness")   // armed, never disarmed
        var sent: [WatchAlertMessage] = []
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true),
                                                relaySend: { sent.append($0) })
        TestIsolation.track(services.engine)
        let interruption = try XCTUnwrap(services.eventStore.events.first { $0.interrupted == true },
                                         "the engine records the interruption at launch")
        XCTAssertTrue(sent.contains { $0.eventID == interruption.id && $0.kind == .tamper },
                      "and the relay, already listening, sends it to the watch")
    }

    /// The installed app's launch gives the relay no sender: the relay switches the link to the watch on, as the one that
    /// WatchConnectivity answers to, and each alert goes into that link. Without any of it the owner's watch hears nothing from an
    /// iPhone that has no internet, and nothing says so. Every other test puts a sender of its own in the link's place (BACKLOG 290,
    /// the audit's 110, 111, 114 and 115).
    func testTheLaunchsOwnRelaySwitchesTheWatchLinkOnAndSendsThroughIt() throws {
        let activations = try WatchActivations()
        WatchLink.shared.becameInactive()   // it holds what it is given, whatever ran before
        defer {
            WatchLink.shared.becameInactive()
            activations.end()
        }
        UserDefaults.standard.set(0.5, forKey: "com.malinois.armedSession.brightness")   // armed, never disarmed
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true))
        TestIsolation.track(services.engine)
        XCTAssertEqual(activations.asks, 1, "the launch switches the link to the watch on")
        XCTAssertTrue(WCSession.default.delegate === WatchLink.shared, "and WatchConnectivity answers to that link")
        let interruption = try XCTUnwrap(services.eventStore.events.first { $0.interrupted == true },
                                         "- a control: the engine records the interruption at launch")
        let session = StandInWatchSession()
        session.ready = true
        WatchLink.shared.activationCompleted(.activated, on: session)   // the link is up, a watch with Malinois at its other end
        XCTAssertTrue(session.queued.contains(interruption.id), "the alert about the interruption goes to the watch")
    }
}
