//
//  Item290TamperSoundTests.swift
//  MalinoisTests
//
//  Malinois's own sound for a tamper alert on the owner's other iPhones and iPads (ADR 0143). The alert extension gives it to an alert
//  that it shows Time Sensitive and that came with a sound: a tamper alert, and the test alert. Everything else keeps what was sent, and
//  so does a tamper alert where the app lacks the file: no alert may lose its sound over this.
//

import AudioToolbox
import AVFoundation
import CloudKit
import UserNotifications
import XCTest
@testable import Malinois

final class Item290TamperSoundTests: XCTestCase {
    private static var own: UNNotificationSound { UNNotificationSound(named: UNNotificationSoundName("tamper-alert.wav")) }
    private static let testSubscriptionID = "malinois-test-v2-sub"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var suites: [String] = []

    override func tearDown() {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        super.tearDown()
    }

    private func defaults() throws -> UserDefaults {
        let suite = "Item290TamperSound-\(UUID().uuidString)"
        suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    /// An alert as iCloud's subscription sends it, with the standard sound unless `sound` says otherwise.
    private static func push(_ subscriptionID: String, body: String = "Tamper detected on your device.",
                             sound: UNNotificationSound? = .default) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Malinois"
        content.body = body
        content.sound = sound
        content.userInfo = ["aps": ["alert": ["title": "Malinois", "body": body], "content-available": 1,
                                    "mutable-content": 1, "sound": "default"],
                            "ck": ["ce": 2, "cid": "iCloud.com.johncompton.Malinois", "nid": UUID().uuidString,
                                   "qry": ["dbs": 2, "fo": 1, "rid": "meta-v2-" + UUID().uuidString, "sid": subscriptionID,
                                           "zid": "_defaultZone", "zoid": "_defaultOwner"]]]
        return content
    }

    private static func tamper(sound: UNNotificationSound? = .default) -> UNNotificationContent {
        push(NotificationService.tamperSubscriptionID, sound: sound)
    }

    /// A run of tamper alerts, ten seconds apart, each through the extension's delivery and its record.
    private func delivered(_ count: Int, sound: UNNotificationSound? = .default, app: URL = TamperSound.thisApp,
                           defaults: UserDefaults) -> [UNNotificationContent] {
        (0..<count).map { place in
            NotificationService.deliver(Self.tamper(sound: sound), now: now.addingTimeInterval(Double(place) * 10),
                                        defaults: defaults, key: "burst", app: app)
        }
    }

    // MARK: - Which alerts have it

    /// Red: the standard sound.
    func testATamperAlertHasMalinoissOwnSound() throws {
        XCTAssertNotEqual(Self.own, .default, "- a control: the two can be told apart")
        let shown = try XCTUnwrap(delivered(1, defaults: defaults()).first)
        XCTAssertEqual(shown.sound, Self.own)
        XCTAssertEqual(shown.interruptionLevel, .timeSensitive)
        XCTAssertEqual(shown.body, "Tamper detected on your device.", "the words as sent")
        XCTAssertEqual(NotificationService.leveled(Self.tamper(), now: now).sound, Self.own, "and by the push alone")
    }

    /// The test alert is there to show how a tamper alert arrives, so it sounds like one; through the extension's own entry. Red: the
    /// standard sound.
    func testTheTestAlertSoundsLikeATamperAlert() throws {
        XCTAssertEqual(Self.testSubscriptionID, CloudExfiltrator.testSubscriptionID, "- a control: the test's subscription")
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: Self.push(Self.testSubscriptionID, body: TestAlert.alertBody),
                                            trigger: nil)
        var shown: UNNotificationContent?
        NotificationService().didReceive(request) { shown = $0 }
        XCTAssertEqual(try XCTUnwrap(shown).sound, Self.own)
        XCTAssertEqual(shown?.body, TestAlert.alertBody)
    }

    /// An alert that was sent without a sound gets none.
    func testAnAlertThatCameWithoutASoundStaysWithoutOne() throws {
        let shown = try XCTUnwrap(delivered(1, sound: nil, defaults: defaults()).first)
        XCTAssertEqual(shown.interruptionLevel, .timeSensitive, "- a control: shown as a tamper alert")
        XCTAssertNil(shown.sound)
        XCTAssertNil(NotificationService.leveled(Self.tamper(sound: nil), now: now).sound)
        XCTAssertNil(NotificationService.leveled(Self.push(Self.testSubscriptionID, sound: nil), now: now).sound)
    }

    /// The first three of a burst have Malinois's sound, the rest none; ten minutes after the last that sounded, the next one has
    /// Malinois's again (ADRs 0061 and 0113). Red: the standard sound.
    func testOneOfABurstStaysQuietAndTheReminderHasTheSound() throws {
        let defaults = try defaults()
        XCTAssertEqual(delivered(5, defaults: defaults).map(\.sound), [Self.own, Self.own, Self.own, nil, nil])
        AlertBurst.commit(AlertBurst.Record(arrivals: [now.addingTimeInterval(580)], burstLast: now.addingTimeInterval(580),
                                            lastSounded: now.addingTimeInterval(20)), defaults: defaults, key: "burst")
        let reminder = NotificationService.deliver(Self.tamper(), now: now.addingTimeInterval(620), defaults: defaults, key: "burst")
        XCTAssertEqual(reminder.sound, Self.own, "the reminder")
        let burst = [30.0, 20, 10].map { now.addingTimeInterval(-$0) }
        XCTAssertNil(NotificationService.leveled(Self.tamper(), earlierTamperArrivals: burst, now: now).sound, "and by the push alone")
    }

    /// "Disarmed" and whatever else comes keep all that was sent, the standard sound with it.
    func testDisarmedAndAnythingElseKeepWhatWasSent() {
        let disarmed = Self.push(CloudExfiltrator.makeDisarmSubscription().subscriptionID, body: "Malinois was disarmed.")
        XCTAssertEqual(NotificationService.leveled(disarmed, now: now).sound, .default)
        for sent in [disarmed, Self.push("another-sub"), Self.push("another-sub", sound: nil)] {
            XCTAssertEqual(NotificationService.leveled(sent, now: now), sent)
        }
    }

    /// On the Apple Watch nothing changes: iCloud's copy keeps the sound that was sent, the iPhone's own copy the watch's standard one.
    func testTheWatchKeepsItsOwnSound() throws {
        let fromICloud = WatchNotificationService.deliver(Self.push(WatchAlertPairing.tamperSubscriptionID), deliveredIdentifiers: [],
                                                          now: now, defaults: try defaults(), key: "burst")
        XCTAssertEqual(fromICloud.interruptionLevel, .timeSensitive, "- a control: shown as a tamper alert")
        XCTAssertEqual(fromICloud.sound, .default)
        let relayed = WatchRelayInbox.request(for: WatchAlertMessage(kind: .tamper, eventID: UUID(), at: now), now: now)
        XCTAssertEqual(relayed.content.sound, .default)
    }

    // MARK: - Where iOS hands an alert over

    /// What the extension answers to iOS for `content`: through `didReceive` itself, with the clock, the record and the app that it takes there.
    private func answered(_ content: UNNotificationContent) throws -> UNNotificationContent {
        var shown: UNNotificationContent?
        NotificationService().didReceive(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { shown = $0 }
        return try XCTUnwrap(shown, "answered at once")
    }

    private func forgetArrivals() {
        for key in [AlertBurst.arrivalsKey, AlertBurst.burstKey(AlertBurst.arrivalsKey)] { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// Each alert in turn: three tamper alerts, the fourth of the burst, the one that sounds again ten minutes after the last that did, the one
    /// after that, the test alert and "disarmed". Red: a tamper alert's sound was asked of a helper alone, so the entry could hand over another.
    func testTheEntryGivesEachAlertItsSound() throws {
        forgetArrivals()
        defer { forgetArrivals() }
        let run = try (0..<4).map { _ in try answered(Self.tamper()) }
        XCTAssertEqual(run.map(\.sound), [Self.own, Self.own, Self.own, nil], "three, and the fourth is quiet")
        XCTAssertEqual(run.map(\.interruptionLevel), [.timeSensitive, .timeSensitive, .timeSensitive, .passive])
        let now = Date()
        AlertBurst.commit(AlertBurst.Record(arrivals: [now.addingTimeInterval(-40)], burstLast: now.addingTimeInterval(-40),
                                            lastSounded: now.addingTimeInterval(-610)), defaults: .standard, key: AlertBurst.arrivalsKey)
        XCTAssertEqual(try [answered(Self.tamper()), answered(Self.tamper())].map(\.sound), [Self.own, nil],
                       "the burst goes on: one sounds again after ten minutes, and the next is quiet")
        let test = try answered(Self.push(Self.testSubscriptionID, body: TestAlert.alertBody))
        XCTAssertEqual(test.sound, Self.own, "the test alert, during a burst too")
        XCTAssertEqual(test.interruptionLevel, .timeSensitive)
        let disarmed = Self.push(CloudExfiltrator.makeDisarmSubscription().subscriptionID, body: "Malinois was disarmed.")
        XCTAssertEqual(try answered(disarmed).sound, .default, "\"disarmed\"")
        XCTAssertEqual(try answered(disarmed), disarmed, "and the rest of it as sent")
    }

    /// On a device the code runs from the extension's own bundle, inside the app's, and iOS finds the sound in the app alone. So with the file in
    /// the app a tamper alert has Malinois's sound, and with the file beside the extension alone it has the standard one, and never a name that
    /// iOS wouldn't find. The tests run from the app, so the extension's bundle is put in its place here. Red: it looked in its own bundle.
    func testTheEntryLooksInTheAppAndNotInItsOwnBundle() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item290TamperSound-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder); forgetArrivals() }
        for inTheApp in [true, false] {
            let app = folder.appendingPathComponent("\(inTheApp)/Malinois.app"), own = app.appendingPathComponent("PlugIns/MalinoisNotificationService.appex")
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try Data().write(to: (inTheApp ? app : own).appendingPathComponent("tamper-alert.wav"))
            forgetArrivals()
            let shown = try running(from: own) { try answered(Self.tamper()) }
            XCTAssertEqual(shown.sound, inTheApp ? Self.own : .default, inTheApp ? "the file in the app" : "the file in the extension alone")
            XCTAssertEqual(shown.interruptionLevel, .timeSensitive)
        }
    }

    /// `work` with the bundle at `url` as the one that the code runs from.
    private func running<Answer>(from url: URL, _ work: () throws -> Answer) throws -> Answer {
        let bundle = try XCTUnwrap(Bundle(url: url))
        let main = try XCTUnwrap(class_getClassMethod(Bundle.self, NSSelectorFromString("mainBundle")))
        let stand: @convention(block) (AnyObject) -> Bundle = { _ in bundle }
        let real = method_setImplementation(main, imp_implementationWithBlock(stand))
        defer { method_setImplementation(main, real) }
        XCTAssertEqual(Bundle.main.bundleURL.standardizedFileURL, url.standardizedFileURL, "- a control: the code runs from there")
        return try work()
    }

    // MARK: - No alert loses its sound

    /// Where the app has no such file, the alert keeps the sound that was sent, still Time Sensitive.
    func testWithoutTheFileTheAlertKeepsTheStandardSound() throws {
        let without = FileManager.default.temporaryDirectory.appendingPathComponent("Item290TamperSound-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: without, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: without) }
        let shown = try XCTUnwrap(delivered(1, app: without, defaults: defaults()).first)
        XCTAssertEqual(shown.sound, .default)
        XCTAssertEqual(shown.interruptionLevel, .timeSensitive)
        let test = Self.push(Self.testSubscriptionID)
        XCTAssertEqual(NotificationService.leveled(test, now: now, app: without).sound, .default, "the test alert too")
        try Data().write(to: without.appendingPathComponent("tamper-alert.wav"))
        XCTAssertEqual(NotificationService.leveled(test, now: now, app: without).sound, Self.own, "and with the file it has Malinois's")
    }

    /// iOS looks for the file in the app, not in its extension, so the extension looks there too. Red: it looked beside itself.
    func testTheExtensionLooksInTheAppThatHoldsIt() {
        let app = Bundle.main.bundleURL
        XCTAssertEqual(app.pathExtension, "app", "- a control: the tests run in Malinois")
        let held = app.appendingPathComponent("PlugIns").appendingPathComponent("MalinoisNotificationService.appex")
        XCTAssertEqual(TamperSound.app(of: held).standardizedFileURL, app.standardizedFileURL)
        XCTAssertEqual(TamperSound.app(of: app).standardizedFileURL, app.standardizedFileURL, "the app looks in itself")
        XCTAssertEqual(TamperSound.own(in: TamperSound.app(of: held)), Self.own, "and the file is there")
    }

    // MARK: - The file

    /// The file in the app is one that iOS plays for an alert, and that can be heard. iOS opens it with the call made here first, and an alert
    /// whose file it can't open so has no sound at all, not even the standard one. Then: linear PCM in a WAV or CAF, 1 to 10 seconds (30 is
    /// iOS's limit), not silent and not cut off at the top, and it ends in silence, so that it does not click. Whichever sound is chosen has
    /// to pass this. Red: no file.
    func testTheFileInTheAppIsASoundThatIOSPlays() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: TamperSound.fileName, withExtension: nil), "the app has the file")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, Bundle.main.bundleURL.standardizedFileURL, "at the app's top")
        var sound: SystemSoundID = 0
        XCTAssertEqual(AudioServicesCreateSystemSoundID(url as CFURL, &sound), kAudioServicesNoError, "iOS can open it")
        XCTAssertNotEqual(sound, 0)
        AudioServicesDisposeSystemSoundID(sound)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatLinearPCM)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        XCTAssertTrue((1...10).contains(seconds), "\(seconds) seconds")
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
        let peak = samples.map(abs).max() ?? 0
        XCTAssertTrue((0.25...0.98).contains(peak), "the loudest sample: \(peak)")
        XCTAssertLessThan(samples.suffix(100).map(abs).max() ?? 1, 0.01, "it ends in silence")
    }

    // MARK: - The sample alerts of a development build

    /// Settings' sample alerts, the way to hear the sound with one iPhone: the first is today's tamper alert, and each has the sound that
    /// the real one has. Red: the standard sound, and no sample in today's words.
    func testTheSampleAlertsSoundLikeTheRealOnes() throws {
        let samples = Item76AlertPreviewRow.samples(newest: nil, device: "iPhone")
        let first = try XCTUnwrap(samples.first)
        XCTAssertEqual(first.title, "Malinois")
        XCTAssertEqual(first.body, CloudExfiltrator.makeTamperSubscription().notificationInfo?.alertBody)
        XCTAssertEqual(samples.map(Item76AlertPreviewRow.sound(for:)), [Self.own, nil, .default], "a tamper alert, Vision alone, disarmed")
    }
}
