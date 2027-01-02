//
//  CloudExfiltrator+AlertsLook.swift
//  Malinois
//
//  Whether the account still has the two alerts that tell the owner's other devices of a tamper and of a disarm. Any device on the account can take
//  them away or change them, and this iPhone's own switch goes on saying "on" (ADR 0135). Only the question and its judgement; when Malinois asks,
//  and what it does with the answer, is MonitoringEngine+AlertsLook.swift's.
//

import CloudKit
import Foundation

extension CloudExfiltrator {
    /// The account's alerts as iCloud listed them. `whole`: it handed over every one that it found. An alert that it couldn't hand over is left out
    /// of a listing that ends well, and would otherwise read as removed.
    struct ListedAlerts: Sendable {
        var alerts: [CKSubscription]
        var whole = true
    }

    /// What the account's two alerts are, by one listing.
    enum AlertsFound: Equatable, Sendable {
        case on
        /// One of the two is off.
        case someOff
        case off
    }

    /// Pure (unit-tested): off is an alert that isn't there, that is set to another kind of record, or that has no words (ADR 0135, decision 2). Not every
    /// other change counts as off: whether iCloud gives back every part as it was saved was never seen on a device, and a difference of its own making
    /// would accuse another device on every iPhone. A setup puts right what it can (`subscriptionsToSave`).
    /// Changing an alert's name in a later version would read as off here.
    nonisolated static func alertsFound(in existing: [String: StoredSubscription]) -> AlertsFound {
        let wanted = [makeTamperSubscription(), makeDisarmSubscription()]
        let off = wanted.filter { alert in
            guard let stored = existing[alert.subscriptionID] else { return true }
            return stored.isWordless || stored.shape.map { !$0.isQuery || $0.recordType != alert.recordType } == true
        }
        return off.isEmpty ? .on : off.count < wanted.count ? .someOff : .off
    }

    nonisolated static func alertsFound(in listed: ListedAlerts) -> AlertsFound { alertsFound(in: storedSubscriptions(listed.alerts)) }

    /// One look at the account's alerts, under the account that iCloud names now. Nil where it gave no whole answer, or where `stillCounts` says no
    /// after a wait: then nothing is known.
    func lookAtTheAlerts(stillCounts: @MainActor () -> Bool) async -> (found: AlertsFound, lease: CloudEnrollment.Lease)? {
        guard let lease = await leaseForALook(), stillCounts(), let listed = try? await allSubscriptions(lease: lease),
              listed.whole, enrollment.isCurrent(lease), stillCounts() else { return nil }
        return (Self.alertsFound(in: listed), lease)
    }

    /// A setup is about to put back what `listed` lacks. Where every alert was set up once, somebody took it away: asked once more at once, since one
    /// answer can be wrong. With no whole answer the second time the first stands, since the setup acts on it: put back without a word, nobody would
    /// learn that they were off. `off` nil where nothing is off. `newest`: the list that the setup goes by, the last whole one, since another device may have
    /// changed the alerts between the two.
    func stillOff(_ listed: ListedAlerts, lease: CloudEnrollment.Lease) async -> (off: AlertsFound?, newest: ListedAlerts) {
        guard enrollment.alertsWereSetUp, listed.whole, Self.alertsFound(in: listed) != .on else { return (nil, listed) }
        var newest = listed
        if let again = try? await allSubscriptions(lease: lease), again.whole { newest = again }
        let found = Self.alertsFound(in: newest)
        return (found == .on || !enrollment.isCurrent(lease) ? nil : found, newest)
    }
}
