//
//  MonitoringEngine+ArmedEntries.swift
//  Malinois
//
//  BACKLOG 265's group 6, part 8 (docs/design/arming-share-settings.md; ADR 0115): three silent status entries while an
//  armed session's sensors run, best effort, each once per armed session: the media volume iOS reports below half in a
//  session where a siren can sound, the first new audio output iOS reports, and the battery at or below 20% and 10%
//  while unplugged. Never before the sensors run, while disarmed or in Test sensors. Apart from MonitoringEngine.swift,
//  which sits near the lint size limits.
//

import AVFoundation
import UIKit

/// An audio output of a route as iOS reports it: its type, its identifier and its name.
struct AudioOutputPort: Equatable, Sendable {
    let type: String
    let uid: String
    let name: String

    init(type: String, uid: String, name: String) {
        self.type = type
        self.uid = uid
        self.name = name
    }

    init(_ port: AVAudioSessionPortDescription) {
        self.init(type: port.portType.rawValue, uid: port.uid, name: port.portName)
    }
}

extension MonitoringEngine {
    /// The keys of `armedEntriesLogged`, one per entry, never per name.
    private static let volumeEntry = "volume"
    private static let outputEntry = "output"

    /// Listens for new audio outputs and battery levels from go-live to the disarm.
    func observeArmedEntries() {
        guard armedEntriesObservers.isEmpty else { return }
        let center = NotificationCenter.default
        armedEntriesObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                                        queue: .main) { [weak self] note in
            // Read at the notice, before the siren's request for the speaker can change the route.
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) ?? .unknown
            let previous = (note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?
                .outputs.map(AudioOutputPort.init) ?? []
            let current = AVAudioSession.sharedInstance().currentRoute.outputs.map(AudioOutputPort.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                self.noteOutputRouteChange(reason: reason, previous: previous, current: current,
                                           noticeSession: self.armedSessionName)
            }
        })
        armedEntriesObservers.append(center.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil,
                                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleBatteryLevelChange() }
        })
    }

    /// Stops listening at the disarm.
    func stopObservingArmedEntries() {
        armedEntriesObservers.forEach { NotificationCenter.default.removeObserver($0) }
        armedEntriesObservers.removeAll()
    }

    // MARK: - (a) The volume

    /// The media volume iOS reports, read on the audio session as it stands, none turned on to read it.
    private var outputVolumeNow: Float {
        #if DEBUG
        if let outputVolumeForTesting { return outputVolumeForTesting() }
        #endif
        return AVAudioSession.sharedInstance().outputVolume
    }

    /// Below half, in an armed session where a siren can sound: once (W19). Read at the five-minute check before its
    /// test for a network, at each return while armed, and as an alarm is about to sound.
    func noteVolumeWhileArmed() {
        guard sessionPhase.sensorsRunning, !armedEntriesLogged.contains(Self.volumeEntry),
              ArmCheck.sirenCanSound(mode: settings.responseMode, alarmOn: settings.jammingResponse),
              outputVolumeNow < 0.5 else { return }
        armedEntriesLogged.insert(Self.volumeEntry)
        logStateChange(Event.volumeLowKind)
    }

    // MARK: - (b) An output

    /// Pure (unit-tested): the output a route change brings, new by its identifier: none for a change of category or of
    /// input alone, two outputs with one name being two.
    nonisolated static func newOutput(reason: AVAudioSession.RouteChangeReason, previous: [AudioOutputPort],
                                      current: [AudioOutputPort]) -> AudioOutputPort? {
        guard reason == .newDeviceAvailable else { return nil }
        let before = Set(previous.map(\.uid))
        return current.first { !before.contains($0.uid) }
    }

    /// An audio route changed (W20): the first new output of the armed session that was live at the notice, once.
    func noteOutputRouteChange(reason: AVAudioSession.RouteChangeReason, previous: [AudioOutputPort],
                               current: [AudioOutputPort], noticeSession: String) {
        guard sessionPhase.sensorsRunning, noticeSession != Event.noArmedSession, noticeSession == armedSessionName,
              !armedEntriesLogged.contains(Self.outputEntry),
              let output = Self.newOutput(reason: reason, previous: previous, current: current) else { return }
        armedEntriesLogged.insert(Self.outputEntry)
        logStateChange(Event.outputConnectedKind(name: output.name))
    }

    // MARK: - (c) The battery

    /// The battery's level (-1 when iOS does not know it) and state, as iOS reports them.
    private var batteryNow: (level: Float, state: UIDevice.BatteryState) {
        #if DEBUG
        if let batteryForTesting { return batteryForTesting() }
        #endif
        return (UIDevice.current.batteryLevel, UIDevice.current.batteryState)
    }

    /// The battery at 20% or less and not charging now, for the arming list (BACKLOG 276's mythos-18): the rule of the 20%
    /// entry, read before the armed session begins. A level iOS does not know (monitoring off) is no answer.
    var batteryLowNow: Bool {
        let battery = batteryNow
        return Self.batteryLowAtArm(level: battery.level, state: battery.state)
    }

    /// Pure (unit-tested): whether the arming list warns of the battery: a level iOS knows, at 20% or less, unplugged.
    nonisolated static func batteryLowAtArm(level: Float, state: UIDevice.BatteryState) -> Bool {
        level >= 0 && level <= 0.20 && state == .unplugged
    }

    /// Pure (unit-tested): the entry a battery reading earns, from a level iOS knows in a state it reports as unplugged:
    /// the 10% entry at or below 10%, the 20% entry at or below 20% unless either was written.
    nonisolated static func batteryEntryKind(level: Float, state: UIDevice.BatteryState, logged: Set<String>) -> String? {
        guard level >= 0, state == .unplugged else { return nil }
        if level <= 0.10 { return logged.contains(Event.batteryLow10Kind) ? nil : Event.batteryLow10Kind }
        if level <= 0.20, logged.isDisjoint(with: [Event.batteryLow20Kind, Event.batteryLow10Kind]) {
            return Event.batteryLow20Kind
        }
        return nil
    }

    /// The battery while armed (W21, W22): at go-live, each level change, an unplugging and each return.
    func noteBatteryWhileArmed() {
        guard sessionPhase.sensorsRunning else { return }
        let battery = batteryNow
        guard let kind = Self.batteryEntryKind(level: battery.level, state: battery.state, logged: armedEntriesLogged)
        else { return }
        armedEntriesLogged.insert(kind)
        logStateChange(kind)
    }

    /// The battery's level changed (part 8 (c)).
    func handleBatteryLevelChange() { noteBatteryWhileArmed() }
}
