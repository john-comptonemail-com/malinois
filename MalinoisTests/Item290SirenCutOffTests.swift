//
//  Item290SirenCutOffTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 22: the siren sounds, a call comes, and iOS silences the siren. It comes back after the call, or not, and nothing said so. Here:
//  what the siren remembers of it, until the alert's end takes it. Written before it remembered anything, red at that commit unless marked a guard. The shorter entry,
//  for a siren that was cut off without a cause that Malinois can name, came after (the developer, 2026-12-28).
//

import AVFoundation
import XCTest
@testable import Malinois

@MainActor
final class Item290SirenCutOffTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290SirenCutOff")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func sounding() -> SirenPlayer {
        let siren = SirenPlayer()
        siren.start()
        XCTAssertTrue(Item265ArmingRig.pump(until: { siren.isPlaying }, timeout: 3), "the siren sounds - a control")
        return siren
    }

    /// iOS tells of an interruption that begins, with its reason, a call's unless it says otherwise, or with none; or of its end.
    private func tell(_ type: AVAudioSession.InterruptionType, _ reason: AVAudioSession.InterruptionReason? = .default) {
        var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if type == .began { info[AVAudioSessionInterruptionReasonKey] = reason?.rawValue }
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: info)
    }

    /// Another app's audio, a call's most often, cuts the siren off. The alert remembers it, though the siren comes back, and once however often it was; the
    /// alert's end takes it, and the next one starts clean. Where iOS gives no reason, no cause is named. Red: it was forgotten; and since, the missing reason was a call.
    func testTheAlertRemembersThatItsSirenWasCutOff() {
        for (reason, cutOff) in [(nil, .causeNotKnown), (.default, .audioTaken)] as [(AVAudioSession.InterruptionReason?, SirenPlayer.CutOff)] {
            let siren = sounding()
            defer { siren.stop() }
            XCTAssertNil(siren.cutOff, "a control")
            tell(.began, reason)
            XCTAssertEqual(siren.cutOff, cutOff)
            tell(.ended)
            XCTAssertEqual(siren.cutOff, cutOff, "it came back, and it was cut off all the same")
            tell(.began, reason)
            XCTAssertEqual(siren.cutOff, cutOff)
            XCTAssertEqual(siren.takeAlertOutcome(), .sounded, "it sounded in this alert, as before")
            XCTAssertNil(siren.cutOff, "taken once")
        }
        let siren = sounding()
        tell(.began)
        siren.stop()
        XCTAssertNil(siren.cutOff, "a stop forgets it")
    }

    // MARK: - The entry

    private static let words = "The siren was interrupted during an alert: a call or another app took the audio"

    /// Armed in Siren mode; an alert lasts so many seconds.
    private func armed(alert seconds: TimeInterval) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = seconds
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.jammingResponse = false
            $0.enabledSensors = [.touch, .motion]
        }
        Item265ArmingRig.arm(phone)
        return phone
    }

    private func trip(_ phone: Item265ArmingPhone, line: UInt = #line) {
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.isPlaying && phone.engine.state == .armed }, timeout: 4), "the siren sounds - a control", line: line)
    }

    private func sirens(_ phone: Item265ArmingPhone) -> [String] { phone.store.events.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("siren") } }

    /// A call cuts the siren off, twice in one alert. As the alert ends the log has one entry, in the approved words, whether or not the siren came back. The next
    /// alert, which nobody interrupts, has none. Red: no entry.
    func testASirenThatACallCutOffIsToldAsTheAlertEnds() throws {
        let phone = armed(alert: 1.5)
        defer { phone.engine.disarm() }
        trip(phone)
        tell(.began)
        tell(.ended)
        tell(.began)
        XCTAssertEqual(sirens(phone), [], "not while the alert goes on")
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the alert ends by itself - a control")
        XCTAssertEqual(sirens(phone), ["sirenInterrupted"])
        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "sirenInterrupted" })
        XCTAssertEqual(entry.sensorSummary, Self.words)
        XCTAssertEqual(entry.armedSession, phone.engine.armedSessionName)
        trip(phone)
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 6), "the next one ends - a control")
        XCTAssertEqual(sirens(phone), ["sirenInterrupted"], "once")
    }

    /// The owner comes back and disarms while the alert goes on: the entry is there, of that armed session, and before "Monitoring disarmed". Red: no entry.
    func testAtADisarmItStandsBeforeDisarmed() throws {
        let phone = armed(alert: 60)
        trip(phone)
        tell(.began)
        phone.engine.disarm()
        let kinds = phone.store.events.reversed().compactMap(\.stateChange)
        XCTAssertEqual(kinds.suffix(2), ["sirenInterrupted", "disarmed"], "\(kinds)")
        let entries = phone.store.events.filter { ["sirenInterrupted", "disarmed"].contains($0.stateChange) }
        XCTAssertEqual(Set(entries.map(\.armedSession)).count, 1, "of one armed session")
    }

    /// A siren that never played has the entry it had, and only that; and one that nobody interrupted has none. A guard.
    func testASirenThatNeverPlayedHasItsOwnEntryAlone() {
        let phone = armed(alert: 60)
        phone.engine.siren.activationFailuresForTesting = 1_000
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.siren.soundRequestsForTesting >= 1 }, timeout: 3), "asked to sound - a control")
        tell(.began)
        phone.engine.disarm()
        XCTAssertEqual(sirens(phone), ["sirenNotSounded"])
        Item265ArmingRig.arm(phone)
        phone.engine.siren.activationFailuresForTesting = 0
        trip(phone)
        phone.engine.disarm()
        XCTAssertEqual(sirens(phone), ["sirenNotSounded"], "the next armed session's played, and nobody interrupted it")
    }

    /// iOS silences the siren for another reason, or Malinois's own camera may have had the audio: the shorter entry, which names no cause, of the armed session it was in and
    /// before "Monitoring disarmed"; Home asks for the log. A call in the same alert is a cause that is known, whichever came first: one entry, that one's. Red: nothing.
    func testASirenThatWasCutOffWithoutAKnownCauseHasTheShorterEntry() throws {
        enum Happens { case aCall, anUnpluggedDevice, noReason, itsEnd, itsOwnCamera }
        let cases: [(name: String, happen: [Happens], kind: String)] = [
            ("another reason", [.anUnpluggedDevice], "sirenInterruptedNoCause"),
            ("no reason", [.noReason], "sirenInterruptedNoCause"),
            ("no reason, then a call", [.noReason, .itsEnd, .aCall], "sirenInterrupted"),
            ("its own camera", [.itsOwnCamera, .aCall], "sirenInterruptedNoCause"),
            ("then a call", [.anUnpluggedDevice, .itsEnd, .aCall], "sirenInterrupted"),
            ("a call before it", [.aCall, .itsEnd, .anUnpluggedDevice], "sirenInterrupted")]
        for (name, happen, kind) in cases {
            let phone = armed(alert: 60), before = Set(phone.store.events.map(\.id))
            trip(phone)
            for thing in happen {
                switch thing {
                case .aCall: tell(.began)
                case .anUnpluggedDevice: tell(.began, AVAudioSession.InterruptionReason(rawValue: 4))
                case .noReason: tell(.began, nil)
                case .itsEnd: tell(.ended)
                case .itsOwnCamera: phone.engine.siren.noteOwnMicrophoneLate()
                }
            }
            phone.engine.disarm()
            let own = phone.store.events.filter { !before.contains($0.id) }.reversed()
            XCTAssertEqual(own.compactMap(\.stateChange).suffix(2), [kind, "disarmed"], name)
            guard kind == "sirenInterruptedNoCause", let entry = own.first(where: { $0.stateChange == kind }) else { continue }
            XCTAssertEqual(entry.sensorSummary, "The siren was interrupted during an alert", name)
            XCTAssertEqual(entry.armedSession, own.last?.armedSession, name)
            XCTAssertEqual(HomeAfterDisarm.place(ofKind: kind), .readTheLog, name)
        }
    }

    /// The siren has stopped though iOS told of nothing, as where the camera lets the microphone go late. Malinois starts it again, or finds it silent as the alert ends:
    /// the shorter entry, once, whether or not it came back. Red: nothing.
    func testASirenThatIsFoundSilentIsTold() {
        for (name, again, failures) in [("it came back", true, 0), ("it didn't", true, 1_000), ("nobody had looked yet", false, 0)] {
            let phone = armed(alert: 60), before = Set(phone.store.events.map(\.id))
            trip(phone)
            phone.engine.siren.silenceForTesting()
            phone.engine.siren.activationFailuresForTesting = failures
            if again {
                phone.engine.siren.ensureSounding()
                XCTAssertEqual(phone.engine.siren.isPlaying, failures == 0, "\(name) - a control")
            }
            phone.engine.disarm()
            let own = phone.store.events.filter { !before.contains($0.id) }.reversed().compactMap(\.stateChange)
            XCTAssertEqual(own.suffix(2), ["sirenInterruptedNoCause", "disarmed"], name)
            XCTAssertEqual(own.count { $0.hasPrefix("siren") }, 1, "\(name), once")
        }
    }

    /// Somebody goes on handling the phone, and a flood's alarm takes the siren over. As Sound stops for the siren, Malinois hands iOS's audio back, which silences
    /// whatever plays. It stopped Sound for the second alarm once more, cut its own siren for a moment, and the log said that the siren was interrupted. Red: stopped
    /// twice, and that entry.
    func testASecondAlarmDoesNotCutTheSirenThatSounds() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 60
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.jammingResponse = true
            $0.enabledSensors = [.touch, .motion, .audio]
        }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        audio.recorderStartForTesting = { (true, true) }
        audio.recordingForTesting = { true }
        audio.currentLevelForTesting = { -50 }
        var stops = 0
        audio.deactivateAudioSessionForTesting = { [weak engine = phone.engine] in
            stops += 1
            engine?.siren.silenceForTesting()   // what iOS does to a sound that plays
        }
        Item265ArmingRig.arm(phone)
        let earlier = stops
        for _ in 1...10 { trip(phone) }
        XCTAssertNil(phone.engine.escalation, "a trip's own alarm - a control")
        XCTAssertEqual(stops - earlier, 1, "Sound stops for the siren - a control")
        trip(phone)
        XCTAssertEqual(phone.engine.escalation, .flood, "the second alarm - a control")
        XCTAssertEqual(stops - earlier, 1, "and not once more")
        phone.engine.disarm()
        XCTAssertEqual(sirens(phone), [], "nobody interrupted it")
    }

    // MARK: - What cuts it off, and what doesn't

    /// iOS gives other reasons too: a device that was unplugged, a microphone that was muted, an app that was suspended. No call and no other app took the audio then, so
    /// the siren was cut off, and no cause is named; nor where Malinois's own camera may have had the audio. Red: nothing was remembered.
    func testOtherReasonsNameNoCause() {
        for raw: UInt in [1, 2, 4] {   // suspended, muted, unplugged
            let siren = sounding()
            tell(.began, AVAudioSession.InterruptionReason(rawValue: raw))
            XCTAssertEqual(siren.cutOff, .causeNotKnown, "reason \(raw)")
            siren.stop()
        }
        let late = sounding()
        late.noteOwnMicrophoneLate()
        XCTAssertNil(late.cutOff, "nothing yet")
        tell(.began)
        XCTAssertEqual(late.cutOff, .causeNotKnown, "Malinois's own camera may have had the audio")
        late.stop()
    }

    /// The siren was found silent, no cause known, and doesn't start again. A call that comes only now cut off nothing: the cause stays unknown. Once it has started
    /// again, a call that cuts it off is the cause. Red: the later call was blamed for the silence before it.
    func testALaterCallIsNotTheCauseOfAnEarlierSilence() {
        for startsAgain in [false, true] {
            let siren = sounding()
            siren.silenceForTesting()
            siren.activationFailuresForTesting = startsAgain ? 0 : 1_000
            siren.ensureSounding()
            XCTAssertEqual(siren.isPlaying, startsAgain, "a control")
            XCTAssertEqual(siren.cutOff, .causeNotKnown, "found silent - a control")
            tell(.began)
            XCTAssertEqual(siren.cutOff, startsAgain ? .audioTaken : .causeNotKnown, "started again: \(startsAgain)")
            siren.stop()
        }
    }

    /// iOS tells late that an interruption is over, and the siren sounds already: it goes on, loud, and is not built anew. Red: Malinois stopped its own siren, and where
    /// that start failed the log said that it was interrupted.
    func testAnInterruptionsLateEndLeavesASirenThatSoundsAlone() {
        let siren = sounding()
        siren.activationFailuresForTesting = 1
        tell(.ended)
        XCTAssertTrue(siren.isPlaying, "it sounds on")
        XCTAssertNil(siren.cutOff)
        XCTAssertEqual(siren.fadesForTesting.last, SirenPlayer.Fade(level: 1, seconds: 0), "loud from here")
        siren.stop()
    }

    /// Nothing is said of a siren that never played, which has an entry of its own, or of one whose alert is over. A guard.
    func testASirenThatNeverPlayedOrIsOverWasNotCutOff() {
        let silent = SirenPlayer()
        silent.activationFailuresForTesting = 100
        silent.start()
        tell(.began)
        XCTAssertNil(silent.cutOff, "it never played")
        silent.stop()
        let over = sounding()
        over.stop()
        tell(.began)
        XCTAssertNil(over.cutOff, "the alert is over")
    }
}
