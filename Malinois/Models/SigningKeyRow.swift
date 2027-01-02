//
//  SigningKeyRow.swift
//  Malinois
//
//  The signing key in Settings.
//  A check ties an evidence ZIP to the key that signed it; the row shows the owner that key,
//  as the verifier names a key, with Copy for the whole ID, so they can give it to someone before sending one. Before
//  Apple has certified a key, it says the key waits for Apple. No row where this iPhone cannot sign.
//

import Foundation

/// What Settings shows of the phone's signing key (`EvidenceSigner.signingKey()`).
enum SigningKey: Equatable, Sendable {
    /// The certified key in use, by its ID.
    case certified(Data)
    /// No certified key yet: a new install or a new iPhone, or one App Attest lost, until Apple certifies the next.
    case waitingForApple
}

/// The Settings row for the signing key. Pure, so the tests read it.
enum SigningKeyRow {
    static let title = "Signing key"
    static let waiting = "Waiting for Apple to certify it (needs a network connection)"
    /// Under the row while a key is certified. It asks for the whole ID, which Copy gives, and says where the check prints the
    /// one to compare with it (ADR 0130): the eight characters in the row are too few. "Each evidence ZIP", and "one" for the
    /// ZIP in the sentence after, since a set-aside log's ZIP is not signed.
    static let footer = "Each evidence ZIP you share is signed with this key, and its check prints the whole ID under THE EXPORT. "
        + "Give someone the whole ID (tap Copy) before you send them one, and they can tell it was signed on this iPhone. Malinois "
        + "makes a new key after it is deleted and installed again, on a new iPhone, or if Apple's App Attest loses this one."
    static let copy = "Copy"

    /// The row's value: a certified key's first eight characters as the verifier names a key ("5521c718…"), or that it
    /// waits for Apple.
    static func value(_ key: SigningKey) -> String {
        switch key {
        case .certified(let id): String(EvidenceHash.hex(id).prefix(8)) + "…"
        case .waitingForApple: waiting
        }
    }

    /// What Copy puts on the clipboard: the key's whole ID (64 characters); nil while there is no certified key.
    static func copyText(_ key: SigningKey) -> String? {
        guard case .certified(let id) = key else { return nil }
        return EvidenceHash.hex(id)
    }
}
