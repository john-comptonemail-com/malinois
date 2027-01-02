//
//  MonitoringEngine+CleanUpOwed.swift
//  Malinois
//
//  Settings' "Free up iCloud space…" and its entry in the Event Log. Photos can be gone before the entry is written, so it is noted before the first
//  deletion, and a start finds the note where Malinois was closed in between (ADR 0136).
//

import Foundation

/// A clean-up by hand whose entry is still to be written, in the settings store: the entry's ID, the age that was chosen, when the first deletion was sent,
/// this iPhone's identifier, and whether the entry stays on this iPhone.
struct CleanUpOwed: Equatable {
    static let key = "com.malinois.retention.cleanUpOwed"

    let id: UUID
    let months: Int
    let at: Date
    let device: UUID?
    let staysOnThisPhone: Bool

    static var noted: CleanUpOwed? {
        guard let stored = UserDefaults.standard.dictionary(forKey: key), let id = (stored["id"] as? String).flatMap(UUID.init(uuidString:)),
              let months = stored["months"] as? Int, let at = stored["at"] as? Date else { return nil }
        return CleanUpOwed(id: id, months: months, at: at, device: (stored["device"] as? String).flatMap(UUID.init(uuidString:)),
                           staysOnThisPhone: stored["stays"] as? Bool ?? true)
    }

    func note() {
        var stored: [String: Any] = ["id": id.uuidString, "months": months, "at": at, "stays": staysOnThisPhone]
        stored["device"] = device?.uuidString
        UserDefaults.standard.set(stored, forKey: Self.key)
    }

    /// The note goes, if it is still this one.
    func settle() {
        if Self.noted?.id == id { UserDefaults.standard.removeObject(forKey: Self.key) }
    }

    /// Not one that a backup brought from another iPhone. One without an identifier counts as this iPhone's: an entry too many hides nothing. Nil while the
    /// Keychain can't say which iPhone this is.
    var isThisIPhones: Bool? { device == nil ? true : DeviceIdentity.current().map { $0 == device } }
}

extension MonitoringEngine {
    /// Settings' "Free up iCloud space…": iCloud's full photos and clips of the events whose iCloud record is older than `months` are deleted, never one
    /// younger than 30 days. The Event Log records it: how many events iCloud deleted a file of, and "some couldn't be deleted" where part of it failed; where
    /// iCloud confirmed no deletion that was sent, that some may be gone. No entry where nothing was there to delete. Noted before the first deletion, with
    /// the account that the entry goes to (ADR 0098), under the entry's ID; the note goes once a saved log holds the entry. The daily automatic clean-up
    /// writes its own entry, once per period (ADR 0114).
    @discardableResult
    func freeUpICloudSpace(monthsOld months: Int) async -> CloudExfiltrator.CloudPurgeResult {
        writeTheEntryOfACleanUpCutOff()   // what an earlier one still owes comes first
        var owed: CleanUpOwed?
        let result = await cloud.purgeFullMedia(monthsOld: months, stillWanted: {   // asked just before each batch is sent
            if owed == nil { owed = oweACleanUpsEntry(months) }
            return true
        })
        guard let owed else { return result }   // nothing was sent
        let kind: StatusKind
        if result.eventsDeleted > 0 {
            kind = .iCloudMediaPurged(Event.ICloudMediaPurged(months: months, events: result.eventsDeleted, failed: result.failed))
        } else if result.deletionFailed {
            kind = .iCloudMediaPurgeUnconfirmed(months: months)
        } else {
            owed.settle()
            return result
        }
        logStateChange(kind, id: owed.id, armedSession: Event.noArmedSession,   // begun while disarmed, whenever it ends (ADR 0095)
                       staysOnThisPhone: owed.staysOnThisPhone)
        eventStore.whenOnDisk(owed.id) { owed.settle() }
        return result
    }

    private func oweACleanUpsEntry(_ months: Int) -> CleanUpOwed {
        let owed = CleanUpOwed(id: UUID(), months: months, at: Date(), device: DeviceIdentity.current(),
                               staysOnThisPhone: cloud.enrollment.holdsNewEventsLocal())
        owed.note()
        cloud.enrollment.registerOwedEntry(owed.id, staysOnThisPhone: owed.staysOnThisPhone)
        return owed
    }

    /// At a start, once the event log can be read: a note that is still there is of a clean-up during which Malinois was stopped. How far it got nobody
    /// knows. The entry is dated to the clean-up and goes only where its first writing would have gone; one that is in the log already is not written twice.
    /// Not at a return to the screen, where the note can be of a clean-up under way.
    func writeTheEntryOfACleanUpCutOff() {
        eventStore.whenTheReadingHasSettled { [weak self] in
            guard let self, let owed = CleanUpOwed.noted, let isThisIPhones = owed.isThisIPhones else { return }   // can't be told: the next start
            guard isThisIPhones else { return owed.settle() }
            if !eventStore.events.contains(where: { $0.id == owed.id && !$0.isMirrored }) {
                guard logWrittenAgain(.iCloudMediaPurgeStopped(months: owed.months), id: owed.id, at: owed.at,
                                      noteSays: owed.staysOnThisPhone) else { return }   // the next start
            }
            eventStore.whenOnDisk(owed.id) { owed.settle() }
        }
    }
}
