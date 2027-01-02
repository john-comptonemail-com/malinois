//
//  SirenVolumeSlider.swift
//  Malinois
//
//  Apple's slider for the media volume, the siren's, on the first arming screen, and what Malinois takes the volume to be (ADR 0101, decision 5).
//

import MediaPlayer
import SwiftUI

struct SirenVolumeSlider: UIViewRepresentable {
    let engine: MonitoringEngine
    /// While Guided Access is on: with its Volume Buttons option off, which an app can't see, a drag doesn't set the volume, and the slider can stay where it was let go
    /// (an iPhone 17 Pro, 2026-12-29). So it only shows the volume then. Set once: each change of Guided Access brings a new control, whose slider stands right.
    let isLocked: Bool

    func makeUIView(context: Context) -> UIView {
        var control: UIView = MPVolumeView()
        #if DEBUG
        if let made = Self.controlForTesting?(engine) { control = made }
        #endif
        (control.isUserInteractionEnabled, control.accessibilityElementsHidden, control.alpha) = (!isLocked, isLocked, isLocked ? 0.4 : 1)
        (engine.volumeControl, engine.sliderHasSettled) = (control, false)
        return control
    }

    func updateUIView(_ control: UIView, context: Context) {}

    #if DEBUG
    /// Test-only: what stands for Apple's control, since a Simulator's has no slider to move.
    static var controlForTesting: ((MonitoringEngine) -> UIView)?
    #endif
}

private extension UIView {
    /// The first slider in here. Apple promises none within its control.
    var slider: UISlider? { self as? UISlider ?? subviews.lazy.compactMap(\.slider).first }
}

extension MonitoringEngine {
    /// The media volume; nil where nobody knows it. iOS's own number stays old after a change in Control Center, over the Home Screen or by Apple's slider, until a sound
    /// session is on, as Sound's microphone's or the siren's; the slider followed each change (an iPhone 17 Pro, 2026-12-29). So the slider's place counts, or the last one
    /// seen in this arm, until iOS tells another number than it did then. Not the place of one that was only just shown: a quick Start countdown would take it along for the
    /// whole session. Apple's control without a slider: not known until then. No control in this arm: iOS's number.
    func mediaVolumeNow() -> Float? {
        let number = outputVolumeNow
        if siren.hasMadeTheVolumeKnown { sliderSeen = nil }   // that number is right by then, also where it is what it was before the slider
        if sliderHasSettled, let control = volumeControl, control.window != nil {
            // In iOS's own steps of 5%: dragged to about the middle, it is at half by both.
            sliderSeen = (control.slider.map { ($0.value * 20).rounded() / 20 }, number)
        }
        if let sliderSeen, sliderSeen.number == number { return sliderSeen.place }
        sliderSeen = nil
        return number
    }

    /// The sound goes to headphones or a speaker, whose volume the slider and iOS's number then are. iOS names the iPhone's receiver while a clip's microphone is ready.
    var theVolumeIsAnotherOutputs: Bool {
        SirenPlayer.elsewhere(outputs: siren.currentOutputs().filter { $0.port != .builtInReceiver }) != nil
    }
}
