// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("End-to-end key set archive")
struct NCEndToEndKeySetArchiveTests {
    @Test("Archiving does not change the active credentials")
    func preservesNormalActiveCredentials() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        setKeySet(on: preferences, account: account)
        try preferences.archiveCurrentEndToEndKeySet(account: account)

        #expect(preferences.isEndToEndEnabled(account: account))
        #expect(preferences.getEndToEndCertificate(account: account) == "certificate")
        #expect(preferences.getEndToEndPrivateKey(account: account) == "private-key")
        #expect(preferences.getEndToEndPublicKey(account: account) == "public-key")
        #expect(preferences.getEndToEndPassphrase(account: account) == "passphrase")
    }

    @Test("Archiving preserves active credentials after they are cleared")
    func preservesActiveCredentials() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        setKeySet(on: preferences, account: account)
        let archivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let snapshot = try #require(archivedKeySet)

        preferences.clearCurrentKeysEndToEnd(account: account)

        #expect(preferences.getEndToEndCertificate(account: account) == nil)
        #expect(preferences.getEndToEndPrivateKey(account: account) == nil)
        #expect(preferences.getEndToEndPublicKey(account: account) == nil)
        #expect(preferences.getEndToEndPassphrase(account: account) == nil)

        let archivedKeySets = preferences.getArchivedEndToEndKeySets(account: account)
        #expect(archivedKeySets == [snapshot])
        #expect(snapshot.certificate == "certificate")
        #expect(snapshot.privateKey == "private-key")
        #expect(snapshot.publicKey == "public-key")
        #expect(snapshot.passphrase == "passphrase")
    }

    @Test("Explicit local removal also clears stale server-key state")
    func removalClearsStaleState() {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()

        preferences.setEndToEndServerKeyStale(account: account, stale: true)
        preferences.clearAllKeysEndToEnd(account: account)

        #expect(!preferences.isEndToEndServerKeyStale(account: account))
    }

    @Test("Archiving the same credentials does not create duplicates")
    func avoidsDuplicates() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        setKeySet(on: preferences, account: account)
        let firstArchivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let secondArchivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let firstSnapshot = try #require(firstArchivedKeySet)
        let secondSnapshot = try #require(secondArchivedKeySet)

        #expect(secondSnapshot.identifier == firstSnapshot.identifier)
        #expect(preferences.getArchivedEndToEndKeySets(account: account).count == 1)
    }

    @Test("A partial setup is archived when it contains usable key material")
    func preservesPartialKeyMaterial() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        preferences.setEndToEndPrivateKey(account: account, privateKey: "private-key")

        let archivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let snapshot = try #require(archivedKeySet)

        #expect(snapshot.privateKey == "private-key")
        #expect(snapshot.certificate == nil)
        #expect(snapshot.publicKey == nil)
        #expect(snapshot.passphrase == nil)
    }

    @Test("A damaged snapshot does not hide the others or block archiving")
    func skipsDamagedSnapshot() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        setKeySet(on: preferences, account: account)
        let firstArchivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let firstSnapshot = try #require(firstArchivedKeySet)
        try preferences.keychain.set(Data("damaged".utf8), key: "EndToEndArchivedKeySet_\(account)_\(UUID().uuidString)")

        preferences.setEndToEndPrivateKey(account: account, privateKey: "new-private-key")
        let secondArchivedKeySet = try preferences.archiveCurrentEndToEndKeySet(account: account)
        let secondSnapshot = try #require(secondArchivedKeySet)

        #expect(preferences.getArchivedEndToEndKeySets(account: account) == [firstSnapshot, secondSnapshot])
    }

    @Test("Snapshots are found without an index, also when written by another process")
    func listsSnapshotsWithoutIndex() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
        }

        // Simulates a snapshot written by an extension, which an index would have lost.
        let keySet = try #require(NCEndToEndKeySet(certificate: nil, privateKey: "other-process-key", publicKey: nil, passphrase: nil))
        try preferences.keychain.set(try JSONEncoder().encode(keySet), key: "EndToEndArchivedKeySet_\(account)_\(keySet.identifier)")

        #expect(preferences.getArchivedEndToEndKeySets(account: account) == [keySet])
    }

    @Test("Snapshots of an account sharing the name prefix are not listed")
    func ignoresOtherAccountsWithSamePrefix() throws {
        let account = "e2ee-archive-\(UUID().uuidString)"
        let otherAccount = account + "_other"
        let preferences = NCPreferences()
        defer {
            preferences.clearAllKeysEndToEnd(account: account)
            preferences.clearAllKeysEndToEnd(account: otherAccount)
        }

        setKeySet(on: preferences, account: otherAccount)
        try preferences.archiveCurrentEndToEndKeySet(account: otherAccount)

        #expect(preferences.getArchivedEndToEndKeySets(account: account).isEmpty)
        #expect(preferences.getArchivedEndToEndKeySets(account: otherAccount).count == 1)

        preferences.clearAllKeysEndToEnd(account: account)
        #expect(preferences.getArchivedEndToEndKeySets(account: otherAccount).count == 1)
    }

    private func setKeySet(on preferences: NCPreferences, account: String) {
        preferences.setEndToEndCertificate(account: account, certificate: "certificate")
        preferences.setEndToEndPrivateKey(account: account, privateKey: "private-key")
        preferences.setEndToEndPublicKey(account: account, publicKey: "public-key")
        preferences.setEndToEndPassphrase(account: account, passphrase: "passphrase")
    }
}
