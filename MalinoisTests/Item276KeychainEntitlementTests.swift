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
    /// item removed, and the test goes on, to fail on any Keychain failure of its own. A probe that can't be removed fails the test: it would
    /// lie in the Keychain for good, and say nothing. `add` and `remove`: iOS's own, but where the probe itself is tested.
    static func require(add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) },
                        remove: (CFDictionary) -> OSStatus = { SecItemDelete($0) }) throws {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: probeService,
                                   kSecAttrAccount as String: UUID().uuidString]
        var adding = item
        adding[kSecValueData as String] = Data([1])
        let status = add(adding as CFDictionary)
        if skips(probeStatus: status) { throw XCTSkip("Keychain unavailable in this build") }
        guard status == errSecSuccess else { return }
        let removed = remove(item as CFDictionary)
        guard removed == errSecSuccess else { throw Refused(what: "the probe can't be removed, status \(removed)") }
    }

    /// Goes on where the test's own write to the Keychain went through. Where it didn't, the test is skipped on a build that has no entitlement,
    /// and fails on every other: until 1.18 some fifty checks, for 91 tests, skipped there too, so that a run with a broken write of
    /// the PIN could pass for whoever reads only the failures (f6p2 and neon-4 of 1.16's reviews).
    static func needs(_ written: Bool, orSkips probe: () throws -> Void = { try require() }) throws {
        guard !written else { return }
        try probe()
        throw Refused(what: "the Keychain takes other items, and refused this test's own")
    }

    /// Why the test fails, in words that its failure's line has.
    struct Refused: LocalizedError {
        let what: String
        var errorDescription: String? { what }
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

    /// The probe is really written, is there, and is gone afterwards. One that can't be removed fails the test, one for which there is no
    /// entitlement skips it, and any other refusal lets it go on (f6p4 and f6p5).
    func testTheProbeIsWrittenAndGoesAgain() throws {
        var probe: CFDictionary?
        try KeychainTestEntitlement.require(remove: { item in
            probe = item
            XCTAssertEqual(SecItemCopyMatching(item, nil), errSecSuccess, "it is there")
            return SecItemDelete(item)
        })
        XCTAssertEqual(SecItemCopyMatching(try XCTUnwrap(probe, "it was written"), nil), errSecItemNotFound, "it has gone")
        let left = outcome { try KeychainTestEntitlement.require(add: { _ in errSecSuccess }, remove: { _ in errSecInteractionNotAllowed }) }
        XCTAssertTrue(left is KeychainTestEntitlement.Refused, "\(String(describing: left))")
        let without = outcome { try KeychainTestEntitlement.require(add: { _ in errSecMissingEntitlement }, remove: { _ in errSecSuccess }) }
        XCTAssertTrue(without is XCTSkip, "\(String(describing: without))")
        XCTAssertNil(outcome { try KeychainTestEntitlement.require(add: { _ in errSecIO }, remove: { _ in errSecItemNotFound }) })
    }

    /// A test whose own write was refused is skipped without the entitlement alone; with it, it fails (f6p2, neon-4).
    func testARefusedWriteSkipsOnlyWithoutTheEntitlement() {
        XCTAssertNil(outcome { try KeychainTestEntitlement.needs(true, orSkips: { XCTFail("written: nothing to ask") }) })
        let broken = outcome { try KeychainTestEntitlement.needs(false, orSkips: {}) }
        XCTAssertTrue(broken is KeychainTestEntitlement.Refused, "\(String(describing: broken))")
        let without = outcome { try KeychainTestEntitlement.needs(false, orSkips: { throw XCTSkip("no entitlement") }) }
        XCTAssertTrue(without is XCTSkip, "\(String(describing: without))")
    }

    /// What `step` threw, a skip too, which would otherwise be this test's own.
    private func outcome(_ step: () throws -> Void) -> (any Error)? {
        do { try step() } catch { return error }
        return nil
    }
}
