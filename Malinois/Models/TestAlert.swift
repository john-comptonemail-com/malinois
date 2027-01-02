//
//  TestAlert.swift
//  Malinois
//
//  The test alert (ADR 0102): one tap sends a test to the
//  owner's other devices through iCloud, with a record type and subscription of its own, and to this iPhone's paired
//  Apple Watch through the direct link, each part wherever a real alert's part would go. Pure: what the button shows,
//  what each outcome says, and how soon another test may go.
//

import Foundation

enum TestAlert {
    // MARK: - The words

    /// The button.
    static let buttonTitle = "Send a test alert"
    /// Its caption in Settings; since 1.17 also when to send one again, for alerts that stopped look like a quiet night.
    static let captionText = "Sends a test to your other devices and this iPhone's paired Apple Watch, to show that alerts "
        + "from this iPhone reach them. "
        + "It shows that they arrive now. Send one again after a new iPhone, Apple Account password or Wi-Fi."
    /// The alert itself, on the other devices and the watch, under the title "Malinois".
    static let alertBody = "Test alert: Malinois alerts reach this device."
    /// Neither part went.
    static let notSentLine = "The test wasn't sent."
    /// Only the watch's part went.
    static let watchOnlyLine = "Sent to this iPhone's paired Apple Watch only."
    /// The watch's part went, and iCloud did not answer, so whether its part went is not known.
    static let sentToWatchLine = "Sent to this iPhone's paired Apple Watch."
    /// The alert setup did not finish.
    static let setupFailedLine = "The alerts couldn't be set up in iCloud. Try again in a minute."
    /// iCloud did not answer in time.
    static let noAnswerLine = "iCloud didn't answer. Try again in a minute."
    /// iCloud refused the test, not for a full iCloud.
    static let refusedLine = "iCloud refused the test. Try again later."
    /// The account changed while the test was under way.
    static let accountChangedLine = "The iCloud account changed during the test."
    /// Only the test's own subscription could not be saved.
    static let ownAlertFailedLine = "iCloud couldn't set up the test's own alert. Your tamper and disarm alerts are set up."
    /// Under the button while a test is under way.
    static let sendingLine = "Sending the test…"
    /// Under the button for a minute after a test began.
    static let againLine = "You can send another test in a minute."
    /// Under the greyed button on the first arming screen, where iCloud access was never verified (`underTheList`).
    static let verifyFirstLine = "Verify iCloud access in Settings first."

    /// iCloud's part went, at `at`; the watch named only when its part went too.
    static func sentLine(at: Date, watch: Bool) -> String {
        let time = at.formatted(date: .omitted, time: .shortened)
        let places = watch ? "on your other devices and on this iPhone's paired Apple Watch" : "on your other devices"
        return "Sent at \(time). Within a minute it should show \(places), but not on this iPhone itself. Where it doesn't "
            + "show, check that device's notification settings for Malinois and for any Focus that is on."
    }

    // MARK: - What a test came to

    /// What iCloud's part came to.
    enum ICloudOutcome: Equatable, Sendable {
        /// Not tried, for the reason given in the arm check's own words.
        case notTried(String)
        case sent
        /// Refused for a full iCloud.
        case full
        /// The alert setup did not finish.
        case setupFailed
        /// No answer in time.
        case noAnswer
        /// Refused for another reason.
        case refused
        /// The iCloud account changed during the test.
        case accountChanged
        /// The test's own subscription could not be saved.
        case ownAlertFailed

        /// Why iCloud's part did not go; nil when it went.
        var reason: String? {
            switch self {
            case .notTried(let line): line
            case .sent: nil
            case .full: ArmCheck.iCloudFullLine
            case .setupFailed: TestAlert.setupFailedLine
            case .noAnswer: TestAlert.noAnswerLine
            case .refused: TestAlert.refusedLine
            case .accountChanged: TestAlert.accountChangedLine
            case .ownAlertFailed: TestAlert.ownAlertFailedLine
            }
        }
    }

    /// Pure (unit-tested): the line under the button after a test: what went, then why the rest did not.
    /// Both parts went: `sentLine`. Only the watch's: `watchOnlyLine` and iCloud's reason. Neither: "The test wasn't
    /// sent." and the reason. iCloud's part never goes without the watch's when a watch can take it, as the watch's is
    /// sent after it. With no answer from iCloud, the line claims nothing of iCloud's part, which may have gone: the
    /// reason alone, after "Sent to this iPhone's paired Apple Watch." when the watch's went.
    static func line(iCloud: ICloudOutcome, watchSent: Bool, at: Date) -> String {
        guard let reason = iCloud.reason else { return sentLine(at: at, watch: watchSent) }
        if case .noAnswer = iCloud { return watchSent ? sentToWatchLine + " " + reason : reason }
        return (watchSent ? watchOnlyLine : notSentLine) + " " + reason
    }

    /// Pure (unit-tested): whether a test's line names a full iCloud, as the refusal it met or the reason it was not
    /// tried: the line goes when that refusal does.
    static func namesFullICloud(_ line: String) -> Bool { line.hasSuffix(ArmCheck.iCloudFullLine) }

    // MARK: - The button

    enum Availability: Equatable, Sendable {
        /// Greyed out, with the reason under it.
        case greyed(String)
        /// Greyed out with no reason under it (the last test's line stays): the alerts switch's change is under way, and
        /// the switch reads the owner's old choice until it lands, so no test begins.
        case waiting
        /// Ready. `iCloudReason`: nil when iCloud's part will be tried, else why it cannot go (only the watch's part
        /// goes); `watch`: whether a paired watch running Malinois gets the watch's part.
        case ready(iCloudReason: String?, watch: Bool)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    /// Pure (unit-tested): the button, from what the arm check reads (`ArmCheck.Input`), whether a paired watch running
    /// Malinois gets the watch's part, whether a test is under way, whether the last began less than `interval` ago, and
    /// whether the alerts switch's change is under way. Greyed with the alerts switch off,
    /// while a test is under way, while the switch's change is, with no reason under it, for the minute
    /// after one began, and where neither part can go, with iCloud's reason. Each part goes where a real alert's
    /// part would: the watch's whenever a real alert would reach the watch, iCloud's
    /// whenever its own conditions hold (`iCloudReason`).
    static func availability(_ input: ArmCheck.Input, watchReady: Bool, sending: Bool, tooSoon: Bool,
                             switchChanging: Bool = false) -> Availability {
        guard input.alertsOn else { return .greyed(ArmCheck.alertsOffLine) }
        if sending { return .greyed(sendingLine) }
        if switchChanging { return .waiting }
        if tooSoon { return .greyed(againLine) }
        let reason = iCloudReason(input)
        if let reason, !watchReady { return .greyed(reason) }
        return .ready(iCloudReason: reason, watch: watchReady)
    }

    /// Pure (unit-tested): why iCloud's part cannot go now, in the arm check's own words and its order (ADR 0101); nil
    /// when it can. Backup off (nothing reaches iCloud, so no alert does); no iCloud container or account (with a line
    /// of its own where what is recorded now stays on this iPhone for good); an
    /// installation not verified, unless new events wait for the verified account (as the arm check has it); no
    /// network, or, beside a full iCloud, which a network alone does not end, the full-iCloud line, as the list
    /// has it. Online, a test is tried beside a full iCloud: it may find room again.
    static func iCloudReason(_ input: ArmCheck.Input) -> String? {
        if !input.backupOn { return ArmCheck.backupOffNoAlertsLine }
        // An account status that ended in an error greys nothing: the test's own lookup decides.
        if input.cloudUnavailable || (input.accountUnavailable && !input.accountStatusError) {
            return ArmCheck.staysOnThisPhone(input) ? ArmCheck.iCloudUnavailableUnverifiedLine : ArmCheck.iCloudUnavailableLine
        }
        if ArmCheck.staysOnThisPhone(input) {
            return input.enrollmentDamaged ? CloudEnrollment.damagedRecordLine : ArmCheck.notVerifiedLine(input)
        }
        if !input.online {
            return input.uploadRefused && input.refusedForQuota ? ArmCheck.iCloudFullLine : ArmCheck.noNetworkUploadsLine
        }
        return nil
    }

    /// Pure (unit-tested): what stands under the greyed button on the first arming screen, where the list above it has the reason as a line already: the step alone, where
    /// one step helps. With another account signed in the reason stays, and never "Verify", which would send every new event to that account (`ArmCheck.anotherAccountLine`).
    static func underTheList(_ reason: String) -> String { reason == ArmCheck.iCloudNotVerifiedLine ? verifyFirstLine : reason }

    // MARK: - One a minute

    /// The shortest time between two tests from this iPhone.
    static let interval: TimeInterval = 60
    /// Where this iPhone keeps when its last test began, on the wall clock, across launches.
    static let lastStartKey = "com.malinois.testAlert.lastStart"

    /// Pure (unit-tested): whether another test must wait. In this run of the app, by the clock no setting moves
    /// (`sinceInThisRun`: the seconds since the last began, nil when none began in this run); across launches, by the wall
    /// clock's time of the last (`lastWall`), unless that clock has since been set back past it, which leaves nothing to
    /// measure. One a minute bounds what anyone holding the disarmed iPhone can send (ADR 0102's three cases).
    static func tooSoon(sinceInThisRun: TimeInterval?, lastWall: Date?, now: Date) -> Bool {
        if let sinceInThisRun { return sinceInThisRun < interval }
        guard let lastWall else { return false }
        let elapsed = now.timeIntervalSince(lastWall)
        return elapsed >= 0 && elapsed < interval
    }
}
