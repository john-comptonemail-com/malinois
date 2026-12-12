//
//  MonitoringCloudCoordinator+CleanupEntry.swift
//  Malinois
//
//  The automatic clean-up's entry (ADR 0114): one, the first time a pass deletes a full photo or clip in iCloud under a
//  period on this iPhone.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// The periods this iPhone has reported, with its identifier: preferences restored onto another iPhone report none
    /// there.
    nonisolated static let autoPurgeReportedKey = "com.malinois.retention.autoPurgeReported"
    /// The entry noted before it is written (ADR 0083's order): its ID, its period and this iPhone's identifier.
    nonisolated static let autoPurgeEntryKey = "com.malinois.retention.autoPurgeEntry"

    /// Writes the clean-up's entry when the pass had iCloud delete a full file under a period this iPhone has not
    /// reported: the period, the events of which iCloud deleted a file, and whether part of the pass failed; no armed
    /// session, as a clean-up belongs to none. Its ID is noted first; the period counts as reported once a saved log has
    /// the entry, so a stop in between writes no second entry, and a stop before it writes it, under the noted ID, at the
    /// next deleting pass. Without this iPhone's identifier it writes nothing now.
    func noteAutomaticDeletion(months: Int, _ result: CloudExfiltrator.CloudPurgeResult) {
        guard result.eventsDeleted > 0, let device = DeviceIdentity.current(),
              !Self.reportedPeriods(for: device).contains(months) else { return }
        let id: UUID
        if let noted = Self.notedEntry(for: device), noted.months == months {
            guard !eventStore.events.contains(where: { $0.id == noted.id && !$0.isMirrored }) else {
                Self.markReported(months, for: device)
                return
            }
            id = noted.id
        } else {
            id = UUID()
            UserDefaults.standard.set(["id": id.uuidString, "months": months, "device": device.uuidString] as [String: Any],
                                      forKey: Self.autoPurgeEntryKey)
        }
        let kind = Event.iCloudMediaAutoPurgedKind(Event.ICloudMediaPurged(months: months, events: result.eventsDeleted,
                                                                           failed: result.failed))
        host?.cloudLogStatusEntry(kind, id: id, armedSession: Event.noArmedSession)
        eventStore.whenOnDisk(id) { Self.markReported(months, for: device) }
    }

    private static func reportedPeriods(for device: UUID) -> Set<Int> {
        guard let stored = UserDefaults.standard.dictionary(forKey: autoPurgeReportedKey),
              stored["device"] as? String == device.uuidString else { return [] }
        return Set(stored["months"] as? [Int] ?? [])
    }

    private static func markReported(_ months: Int, for device: UUID) {
        let periods = reportedPeriods(for: device).union([months]).sorted()
        UserDefaults.standard.set(["device": device.uuidString, "months": periods] as [String: Any], forKey: autoPurgeReportedKey)
        if notedEntry(for: device)?.months == months { UserDefaults.standard.removeObject(forKey: autoPurgeEntryKey) }
    }

    private static func notedEntry(for device: UUID) -> (id: UUID, months: Int)? {
        guard let stored = UserDefaults.standard.dictionary(forKey: autoPurgeEntryKey),
              stored["device"] as? String == device.uuidString,
              let id = (stored["id"] as? String).flatMap(UUID.init(uuidString:)),
              let months = stored["months"] as? Int else { return nil }
        return (id, months)
    }
}
