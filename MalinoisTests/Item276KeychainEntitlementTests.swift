//
//  Item276KeychainEntitlementTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 6, task A (gpt6.3-astra's f6a2 on its end look; the owner's "a"): a test that needs the
//  Keychain skips only when the Keychain says the build has no entitlement for it, as on an unsigned build
//  (`CODE_SIGNING_ALLOWED=NO`), asked with a probe item of its own and never by the operation under test. Any other
//  Keychain failure fails the test, as it did before the skips. Written before the change, red at that commit.
//

import Security
import XCTest
@testable import Malinois

/// Whether this build may use the Keychain at all, asked once per test with a probe item of its own (f6a2).
enum KeychainTestEntitlement {
    /// The probe's own service, under which neither the app nor the suite stores anything.
    static let probeService = "Malinois.tests.entitlement-probe"

    /// Pure: whether a probe's status says the build has no Keychain entitlement.
    static func skips(probeStatus status: OSStatus) -> Bool {
        status == errSecMissingEntitlement
    }

    /// Skips the calling test when the Keychain says this build has no entitlement for it; otherwise returns, the probe
    /// item removed, and the test goes on, to fail on any Keychain failure of its own.
    static func require() throws {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: probeService,
                                   kSecAttrAccount as String: UUID().uuidString]
        var adding = item
        adding[kSecValueData as String] = Data([1])
        let status = SecItemAdd(adding as CFDictionary, nil)
        if status == errSecSuccess { SecItemDelete(item as CFDictionary) }
        if skips(probeStatus: status) { throw XCTSkip("Keychain unavailable in this build") }
    }
}

final class Item276KeychainEntitlementTests: XCTestCase {
    /// Only the Keychain's word that the build has no entitlement skips a test; any other answer to the probe lets the
    /// test go on, to fail on its own. Red: every failure skipped.
    func testOnlyAMissingEntitlementSkips() {
        XCTAssertTrue(KeychainTestEntitlement.skips(probeStatus: errSecMissingEntitlement))
        for status in [errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed, errSecDuplicateItem, errSecIO,
                       errSecNotAvailable, errSecItemNotFound] {
            XCTAssertFalse(KeychainTestEntitlement.skips(probeStatus: status), "status \(status)")
        }
    }
}
