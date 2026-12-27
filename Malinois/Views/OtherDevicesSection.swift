//
//  OtherDevicesSection.swift
//  Malinois
//
//  Home's section on the owner's other devices armed now (ADR 0107, which restates ADR 0106; BACKLOG item 248): each
//  device's name, when it was last heard from and its battery, as of its session's latest beat, which the reader fetches
//  whole (ADR 0020's decision 4, as amended). Nothing alerts: ADR 0020's decision 5.
//

import SwiftUI

/// The other devices armed now, on Home in plain view (ADR 0107): what Home read for each, shown. The reads are Home's
/// (`read`), run outside Home's scroll view, so each device is read once a round (round p, GPT-6-o.8); Home's pull to
/// refresh does not restart them (item 271's B).
struct OtherDevicesSection: View {
    let devices: [Heartbeat.ArmedDevice]
    /// Each session's latest answer; the last one stays shown while the next read runs.
    let heard: [UUID: LastHeard]
    /// The sessions whose latest answer was already old as it was read (`Heartbeat.isSilent`; field-15).
    var silent: Set<UUID> = []
    /// Whether the device is online: offline, nothing reads, so a row with no answer says so (round q, GPT-6-p.3).
    let online: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Heartbeat.otherDevicesTitle)
                .font(.subheadline.weight(.semibold))
                .reportedOnScreen(Heartbeat.otherDevicesTitle)
            // Rows that read the section's state, built on the main thread (item 246).
            MainActorForEach(devices, id: \.session) { device in
                row(device)
            }
            Text(Heartbeat.otherDevicesFooter)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .reportedOnScreen(Heartbeat.otherDevicesFooter)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }

    private func row(_ device: Heartbeat.ArmedDevice) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(device.name)
                .font(.subheadline)
                .reportedOnScreen(device.name)
            // The time gone by, in iOS's words, kept current between reads; built on the main thread (item 246).
            MainActorTimelineView(.periodic(from: .now, by: Heartbeat.otherDevicesLinePeriod)) { now in
                // Offline with no answer yet, iCloud could not be asked: ADR 0020's words, not "Checking iCloud".
                let answer = heard[device.session] ?? (online ? nil : .unknown)
                if silent.contains(device.session), case .at(let date, _)? = answer {   // field-15
                    let line = Heartbeat.silentLine(since: date, now: now)
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .read(as: HomeView.spoken(line, warns: true))
                        .reportedOnScreen(line)
                        .reportedFact(HomeView.tintReport(line, warns: true))
                } else {
                    let line = Heartbeat.lastHeardLine(answer, now: now)
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .reportedOnScreen(line)
                }
            }
            if let battery = Heartbeat.batteryLine(heard[device.session]) {
                Text(battery)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(battery)
            }
        }
    }

    /// What starts or ends Home's reads: another device listed or not, the app gone to the background or come forward,
    /// or the connection lost or back.
    struct Reading: Equatable {
        let sessions: [UUID]
        let foreground: Bool
        let online: Bool
    }

    /// Reads each device's latest beat, one device after another, handing each answer to `answer`, then again
    /// `Heartbeat.otherDevicesReadInterval` after the round ends; returns when its task is cancelled (ADR 0107).
    static func read(_ devices: [Heartbeat.ArmedDevice], engine: MonitoringEngine,
                     answer: (UUID, LastHeard) -> Void) async {
        while !Task.isCancelled {
            for device in devices {
                // Offline, nothing is read: a read could only fail (ADR 0107's decision 4; round q).
                guard engine.isOnline else { continue }
                let heard = await engine.lastHeard(session: device.session)
                guard !Task.isCancelled else { return }
                // A read whose failure arrives while the device is offline says nothing new: the row still shows its
                // last answer, and the reads pause offline (round q, GPT-6-p.2). One that arrives after a drop and
                // return within one screen update is a failure online (ADR 0107's limits). Skipped, not returned from:
                // an offline-then-online pair can leave the task's id as it was, and the reads must go on.
                if heard == .unknown, !engine.isOnline { continue }
                answer(device.session, heard)
            }
            try? await Task.sleep(for: .seconds(Heartbeat.otherDevicesReadInterval))
        }
    }
}
