//
//  EndingGuidedAccess.swift
//  Malinois
//
//  How the texts say that Guided Access is ended, and what they call its settings, by the iOS of this iPhone.
//

import Foundation

/// A triple-click of the side (or Home) button ends it. For iOS 18 Apple's pages differ: the one on Guided Access (111795) has a double-click there, the iPhone's
/// guide a triple-click with the passcode, and a double-click only where Face ID or Touch ID may end it. So the texts name both there, the triple-click first, and
/// only there: an app knows its iOS, and nobody else has to read an exception that isn't theirs. Starting it takes a triple-click on every iOS.
enum EndingGuidedAccess {
    static let thisIOS = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    private static func mayTakeADoubleClick(onIOS major: Int) -> Bool { major < 26 }

    /// After a text that ends with the way out; nothing from iOS 26 on.
    static func sentence(onIOS major: Int = thisIOS) -> String {
        mayTakeADoubleClick(onIOS: major) ? " If that does nothing on iOS 18, double-click." : ""
    }

    /// The button behind which Side Button and Volume Buttons are, by the name that this iOS gives it (Apple's guides for iOS 18, 26 and 27).
    static func settingsButton(onIOS major: Int = thisIOS) -> String { major < 26 ? "Options" : "Session Settings" }

    /// On the arming screen once Guided Access is on: after its first time it starts at once, and never shows that button on the way.
    static func changingItsSettings(onIOS major: Int = thisIOS) -> String {
        "To change its settings: triple-click, enter its passcode and tap \(settingsButton(onIOS: major))." + sentence(onIOS: major)
    }

    /// The click in brackets, where it stands inside a sentence. At the end of one that goes on to start Guided Access again, the sentence above would
    /// seem to be about the start.
    static func click(onIOS major: Int = thisIOS) -> String {
        "(triple-click the side (or Home) button" + (mayTakeADoubleClick(onIOS: major) ? "; if that does nothing on iOS 18, double-click" : "") + ")"
    }
}
