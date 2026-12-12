//
//  Item265DamagedEnrollmentTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 5 (docs/design/icloud-devices.md; ADR 0113): a verification record that was read and
//  cannot be decoded, or that a newer version wrote, gets its own notice in Settings, and the Event Log, Home, the arm
//  check and the Test alert row point to it in place of words that send the owner to a button it greys out.
//

import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item265DamagedEnrollmentTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisDamagedEnrollment")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A grant file in the test's folder holding `bytes`, and the enrollment that reads it.
    private func enrollment(_ bytes: Data?) throws -> (CloudEnrollment, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let bytes { try bytes.write(to: file) }
        return (CloudEnrollment(file: file, authenticate: { _ in true }), file)
    }

    private static let undecodable = Data("{ not the grant".utf8)
    /// A well-formed grant file at `version`, every field a grant file has (gpt6.2-astra-15).
    private static func wellFormed(version: Int) -> Data {
        Data(#"{"version":\#(version),"installation":"8A1C3E52-0E44-4F0B-9C1B-6E1D0C3A9F10","owners":{},"remoteOwners":{},"#
             .utf8) + Data(#""migrationSeeded":false}"#.utf8)
    }
    private static let newerVersion = wellFormed(version: 2)

    // MARK: - Settings' notice

    /// A file whose bytes do not decode, and one a newer version wrote, get the damaged file's notice. Red: "Unlock this
    /// device and retry".
    func testADamagedFileGetsItsOwnNotice() throws {
        for bytes in [Self.undecodable, Self.newerVersion] {
            let (enrollment, _) = try enrollment(bytes)
            XCTAssertTrue(enrollment.isDamaged)
            XCTAssertEqual(enrollment.notice, CloudEnrollment.damagedNotice)
            XCTAssertFalse(enrollment.noAccountEverGranted, "no first-run step while it is damaged (-6, -12)")
        }
    }

    /// Control: the newer version's file is well formed, the same file at version 1 reading as a grant file with no account,
    /// so the version check is what refuses the other.
    func testTheNewerVersionsFileIsWellFormed() throws {
        let (enrollment, _) = try enrollment(Self.wellFormed(version: 1))
        XCTAssertFalse(enrollment.isDamaged)
        XCTAssertTrue(enrollment.noAccountEverGranted)
    }

    /// Control: a file whose bytes cannot be read (sealed, or the phone not unlocked since a restart) keeps today's
    /// words, and is not damaged.
    func testAFileNotReadableYetKeepsTodaysWords() throws {
        let (_, file) = try enrollment(Data("{}".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let sealed = CloudEnrollment(file: file, authenticate: { _ in true })
        XCTAssertFalse(sealed.isDamaged)
        XCTAssertTrue(sealed.notice.contains("Unlock this device and retry"), sealed.notice)
    }

    /// A later read that succeeds clears the damaged flag and its words; the notice is set once across reads.
    func testALaterGoodReadClearsTheDamage() async throws {
        let (enrollment, file) = try enrollment(Self.undecodable)
        var notices = 0
        let watching = enrollment.$notice.dropFirst().sink { _ in notices += 1 }
        defer { watching.cancel() }
        for _ in 0..<3 { _ = enrollment.authorize(account: "account-a") }
        XCTAssertEqual(notices, 0, "the damaged notice is not set again at each read")
        let (good, goodFile) = try self.enrollment(nil)
        let granted = await good.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(granted, "a good grant to copy")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: goodFile, to: file)
        _ = enrollment.authorize(account: "account-a")
        XCTAssertFalse(enrollment.isDamaged, "cleared by the good read")
        XCTAssertNotEqual(enrollment.notice, CloudEnrollment.damagedNotice)
    }

    // MARK: - The lines that point to it

    /// The Event Log's line for this phone's events a damaged file stops points to Settings (question 3's A); a record
    /// marked to stay on this iPhone still gives the backup-off reason. Red: the unavailable line.
    func testTheEventLogPointsToTheNotice() throws {
        let (enrollment, _) = try enrollment(Self.undecodable)
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
        XCTAssertEqual(enrollment.uploadHoldReason(for: event), .damaged)
        XCTAssertEqual(CloudEnrollment.UploadHoldReason.damaged.explanation, CloudEnrollment.damagedRecordLine)
        var kept = event
        kept.keptLocal = true
        XCTAssertEqual(enrollment.uploadHoldReason(for: kept), .backupOff)
    }

    /// Verify iCloud access is greyed out while the file is damaged, since it cannot succeed. Red: tappable.
    func testVerifyIsGreyedOutWhileTheFileIsDamaged() {
        XCTAssertFalse(SettingsView.verifyAvailable(guidedAccess: false, busy: false, disarmed: true, enrollmentDamaged: true))
        XCTAssertTrue(SettingsView.verifyAvailable(guidedAccess: false, busy: false, disarmed: true), "control")
    }

    /// Home's paused line points to the notice while the file is damaged. Red: "iCloud is paused. Verify iCloud access…".
    func testHomesPausedLinePointsToTheNotice() {
        XCTAssertEqual(HomeView.iCloudPauseLine(proActive: true, backupOn: true, verified: false, newEventsBound: false,
                                                cloudUnavailable: false, enrollmentDamaged: true),
                       CloudEnrollment.damagedRecordLine)
        XCTAssertEqual(HomeView.iCloudPauseLine(proActive: true, backupOn: true, verified: false, newEventsBound: false,
                                                cloudUnavailable: false), HomeView.iCloudPausedNotice, "control")
    }

    /// The arm check's unverified line, and the Test alert row's reason, greyed or beside a watch-only test, point to
    /// the notice (-12, -42). Red: the unverified line, which points to the greyed button.
    func testTheArmCheckAndTheTestAlertRowPointToTheNotice() {
        var input = ArmCheck.Input()
        input.verified = false
        input.newEventsBound = false
        input.enrollmentDamaged = true
        let lines = ArmCheck.lines(input).map(\.text)
        XCTAssertTrue(lines.contains(CloudEnrollment.damagedRecordLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.iCloudNotVerifiedLine))
        XCTAssertEqual(TestAlert.iCloudReason(input), CloudEnrollment.damagedRecordLine)
        XCTAssertEqual(TestAlert.availability(input, watchReady: false, sending: false, tooSoon: false),
                       .greyed(CloudEnrollment.damagedRecordLine), "greyed with no watch")
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false),
                       .ready(iCloudReason: CloudEnrollment.damagedRecordLine, watch: true), "beside a watch-only test")
    }

    /// The engine's arm check reads the damage from the enrollment. Red: not read.
    func testTheEnginesArmCheckReadsTheDamage() async throws {
        let (damaged, _) = try enrollment(Self.undecodable)
        let phone = try await Item265Rig.phone(enrollment: damaged)
        XCTAssertTrue(phone.engine.armCheckInput.enrollmentDamaged)
    }
}
