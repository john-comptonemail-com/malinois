//
//  MonitoringEngine+ArmedEntries.swift
//  Malinois
//
//  ADR 0115: three silent status entries while an
//  armed session's sensors run, best effort, each once per armed session: the media volume iOS reports below half in a
//  session where a siren can sound, the first new audio output iOS reports, and the battery at or below 20% and 10%
//  while unplugged; and since 1.17 free storage under 1 GB. Never before the sensors run, while disarmed or in Test sensors. Apart from MonitoringEngine.swift,
//  which sat near the lint size limits.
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
    /// The keys of `tally.entriesLogged`, one per entry, never per name.
    private static let volumeEntry = "volume"
    private static let outputEntry = "output"
    private static let storageEntry = "storage"

    /// Listens for new audio outputs and battery levels from go-live to the disarm.
    func observeArmedEntries() {
        guard armedEntriesObservers.isEmpty else { return }
        tally.volumeWasAtHalf = mediaVolumeNow().flatMap { $0 < 0.5 ? false : theSpeakerIsTheOutput ? true : nil }
        coveredScreenAtGoLive()   // another screen already over Malinois
        for kind in [StatusKind.Fixed.voiceOverOnWhileArming, .assistiveTouchOnWhileArming] where assistiveEntriesOwed.contains(kind.rawValue) {
            logStateChange(.fixed(kind))
        }
        assistiveEntriesOwed = []
        assistiveTouchWasOff = guidedAccessEnabled && !assistiveFeatures.assistiveTouch   // for this armed session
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

    /// The media volume iOS reports, read on the audio session as it stands, none turned on to read it. It can be an old one: `mediaVolumeNow()`.
    var outputVolumeNow: Float {
        #if DEBUG
        if let outputVolumeForTesting { return outputVolumeForTesting() }
        #endif
        return AVAudioSession.sharedInstance().outputVolume
    }

    /// iOS keeps a volume for each output, and `mediaVolumeNow()` is that of the one in use. Where iOS names none, it isn't known to be the speaker's.
    private var theSpeakerIsTheOutput: Bool {
        let outputs = siren.currentOutputs()
        return !outputs.isEmpty && !theVolumeIsAnotherOutputs
    }

    /// Below half, in an armed session where a siren can sound: once, and whether it went there while armed. False where nobody can say, since it was at half or more
    /// as monitoring began and one of the two numbers is another output's, or where it was low by then and the arming list had not said so: Home then asks for the log.
    /// Read at the five-minute check before its
    /// test for a network, at each return while armed, as an alarm is about to sound and as one ends by itself. Not off the screen, nor are storage and the battery: nothing
    /// is monitored there, and the next start would take the entry's time for the last at which monitoring ran. The return asks.
    func noteVolumeWhileArmed() {
        guard isLive, !outages.appAway, !tally.entriesLogged.contains(Self.volumeEntry),
              aSirenCanSound,
              let volume = mediaVolumeNow(), volume < 0.5 else { return }
        tally.entriesLogged.insert(Self.volumeEntry)
        let itWasLow = tally.volumeWasAtHalf == false && tally.theListSaidLowVolume, itWentDown = tally.volumeWasAtHalf == true && theSpeakerIsTheOutput
        logStateChange(.fixed(.volumeLow)) { if !itWasLow { $0.volumeWentBelowHalf = itWentDown } }
    }

    // MARK: - (a2) Storage

    /// Under 1 GB of free storage in an armed session that began with more, or whose look at the ARM tap failed: once.
    /// Read at the five-minute check and at each return. The entry stays on this iPhone (`Event.staysByItsKind`).
    func noteStorageWhileArmed() {
        guard isLive, !outages.appAway, !tally.entriesLogged.contains(Self.storageEntry),
              !ArmCheck.storageIsLow(freeStorageBytes), ArmCheck.storageIsLow(freeStorageNow) else { return }
        tally.entriesLogged.insert(Self.storageEntry)
        logStateChange(.fixed(.storageLow))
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

    /// An audio route changed: the first new output of the armed session that was live at the notice, once.
    func noteOutputRouteChange(reason: AVAudioSession.RouteChangeReason, previous: [AudioOutputPort],
                               current: [AudioOutputPort], noticeSession: String) {
        guard isLive, noticeSession != Event.noArmedSession, noticeSession == armedSessionName,
              !tally.entriesLogged.contains(Self.outputEntry),
              let output = Self.newOutput(reason: reason, previous: previous, current: current) else { return }
        tally.entriesLogged.insert(Self.outputEntry)
        logStateChange(.outputConnected(name: output.name))
    }

    // MARK: - (c) The battery

    /// The battery's level (-1 when iOS does not know it) and state, as iOS reports them.
    private var batteryNow: (level: Float, state: UIDevice.BatteryState) {
        #if DEBUG
        if let batteryForTesting { return batteryForTesting() }
        #endif
        return (UIDevice.current.batteryLevel, UIDevice.current.batteryState)
    }

    /// The battery at 20% or less and not charging now, for the arming list: the rule of the 20%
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
    nonisolated static func batteryEntryKind(level: Float, state: UIDevice.BatteryState, logged: Set<String>) -> StatusKind.Fixed? {
        guard level >= 0, state == .unplugged else { return nil }
        if level <= 0.10 { return logged.contains(Event.batteryLow10Kind) ? nil : .batteryLow10 }
        if level <= 0.20, logged.isDisjoint(with: [Event.batteryLow20Kind, Event.batteryLow10Kind]) {
            return .batteryLow20
        }
        return nil
    }

    /// The battery while armed: at go-live, each level change, an unplugging and each return.
    func noteBatteryWhileArmed() {
        guard isLive, !outages.appAway else { return }
        let battery = batteryNow
        guard let kind = Self.batteryEntryKind(level: battery.level, state: battery.state, logged: tally.entriesLogged)
        else { return }
        tally.entriesLogged.insert(kind.rawValue)
        logStateChange(.fixed(kind))
    }

    /// The battery's level changed.
    func handleBatteryLevelChange() { noteBatteryWhileArmed() }

    // MARK: - VoiceOver and AssistiveTouch switched on, while armed or while arming, since 1.17

    /// Either switched on since the ARM tap, once each, from what iOS says `now`: written at once while the sensors run, and
    /// owed at go-live before, on or off by then (the ARM tap forgets what was switched on while disarmed).
    /// For AssistiveTouch iOS answers only under Guided Access: compared with an
    /// answer that it was off (`assistiveTouchWasOff`), so one that was on all along is none.
    func noteAssistiveFeatures(_ now: AssistiveFeatures) {
        let running = isLive
        if now.voiceOver, !assistiveFeatures.voiceOver {
            if running { logOnceWhileArmed(.voiceOverOn) } else { assistiveEntriesOwed.insert(Event.voiceOverOnWhileArmingKind) }
        }
        if now.assistiveTouch, assistiveTouchWasOff {
            if running { logOnceWhileArmed(.assistiveTouchOn) } else { assistiveEntriesOwed.insert(Event.assistiveTouchOnWhileArmingKind) }
        }
    }

    private func logOnceWhileArmed(_ kind: StatusKind.Fixed) {
        guard tally.entriesLogged.insert(kind.rawValue).inserted else { return }
        logStateChange(.fixed(kind))
    }
}
